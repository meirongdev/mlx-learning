#!/usr/bin/env python3
"""LTX-2.5 text-to-video behind the OpenAI video API on the M2 Pro.

ltx-2-mlx is a CLI: no port, no endpoints, and mlx-serve refuses its packs (they
stay ~25.6 GB resident and do not fit a 32 GB Mac). This wraps the CLI in the
shape LiteLLM's `/v1/videos` already speaks, so the gateway can route a video
alias at this box like any other upstream.

    POST /v1/videos                 multipart / urlencoded / JSON -> queued job
    GET  /v1/videos/<id>            job status (OpenAI VideoObject)
    GET  /v1/videos/<id>/content    the mp4
    GET  /v1  |  /v1/videos         model list (what LiteLLM's video list calls)
    GET  /health                    liveness + queue depth (the one open path)

Everything but /health needs `Authorization: Bearer <key>` from --api-key-file,
loopback included: the tailnet reaches this box through a Tailscale Serve TCP
forward, and connections forwarded that way look local to the process.

One generation at a time. A run peaks near 15 GB of Metal memory, which fits
beside omlx's 10 GB cap but *not* beside a model mlx-serve holds resident
(Qwen-Image-2.1 is 15.8 GB; together they pass the 27 GB wired limit). So a job
waits for mlx-serve to go idle and then refuses instead of over-committing:
taking the memory would swap the whole box, not just slow this job down. Extra
requests queue; a full queue is a 429.

Runs set `AGX_RELAX_CDM_CTXSTORE_TIMEOUT=1` for the child. Without it the macOS
GPU watchdog kills sustained Metal work while the display is awake (macOS 26.x +
MLX 0.31.x regression, mlx#3267) — this box keeps its display awake for up to
`displaysleep`, so a service that only works with the lid shut is not a service.
`--no-relax-gpu-watchdog` turns the variable off; the UI may stutter meanwhile.

Stdlib only — it runs under the repo venv or the system python, and a dependency
here would be another thing to keep installed on a box that is offline often.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import threading
import time
from collections import deque
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import FrameType
from typing import Any
from urllib import error as urlerror
from urllib import request as urlrequest

MAX_BODY_BYTES = 4 * 1024 * 1024  # prompts are text; this is a guard, not a limit
VIDEO_OBJECT = "video"


class Reject(Exception):
    """A request we answer with 4xx and no job."""


@dataclass
class Job:
    id: str
    prompt: str
    width: int
    height: int
    frames: int
    fps: int
    seed: int | None
    audio: bool
    model: str
    created_at: float
    status: str = "queued"  # queued | in_progress | completed | failed
    path: str | None = None
    error: str | None = None
    started_at: float | None = None
    completed_at: float | None = None

    def video_object(self) -> dict[str, Any]:
        out = {
            "id": self.id,
            "object": VIDEO_OBJECT,
            "status": self.status,
            "created_at": int(self.created_at),
            "model": self.model,
            "size": f"{self.width}x{self.height}",
            "seconds": f"{self.frames / self.fps:.3f}",
        }
        if self.completed_at is not None:
            out["completed_at"] = int(self.completed_at)
        if self.error:
            out["error"] = {"code": "generation_failed", "message": self.error}
        return out


class LtxServer:
    def __init__(self, cfg: argparse.Namespace):
        self.cfg = cfg
        self.jobs: dict[str, Job] = {}
        self.queue: deque[str] = deque()
        self.running: str | None = None
        self.lock = threading.Lock()
        self.stopping = threading.Event()
        self.child: subprocess.Popen[bytes] | None = None
        self.out_dir = Path(cfg.out_dir)
        self.out_dir.mkdir(parents=True, exist_ok=True)

    # ── queue ──────────────────────────────────────────────────────────────
    def submit(self, job: Job) -> None:
        with self.lock:
            if len(self.queue) >= self.cfg.max_queue:
                raise Reject(
                    429,
                    "rate_limit_exceeded",
                    f"queue is full ({self.cfg.max_queue} waiting); try again later",
                )
            self.jobs[job.id] = job
            self.queue.append(job.id)

    def next_job(self) -> Job | None:
        with self.lock:
            while self.queue:
                job = self.jobs.get(self.queue.popleft())
                if job is not None and job.status == "queued":
                    self.running = job.id
                    job.status = "in_progress"
                    job.started_at = time.time()
                    return job
            self.running = None
            return None

    def worker(self) -> None:
        while not self.stopping.is_set():
            job = self.next_job()
            if job is None:
                if self.stopping.wait(1.0):
                    break
                continue
            try:
                self.generate(job)
            except Exception as exc:  # a broken job must not kill the worker
                job.status = "failed"
                job.error = f"{type(exc).__name__}: {exc}"
                job.completed_at = time.time()
        self.fail_in_flight("ltx-serve stopped")

    # ── the run ────────────────────────────────────────────────────────────
    def generate(self, job: Job) -> None:
        blocked = self.wait_for_headroom()
        if blocked:
            job.status = "failed"
            job.error = blocked
            job.completed_at = time.time()
            return

        out_path = self.out_dir / f"{job.id}.mp4"
        log_path = self.out_dir / f"{job.id}.log"
        argv = self.build_argv(job, out_path)
        env = dict(os.environ)
        env["PATH"] = child_path()
        if self.cfg.relax_gpu_watchdog:
            env["AGX_RELAX_CDM_CTXSTORE_TIMEOUT"] = "1"
        with log_path.open("wb") as log:
            log.write(b"$ " + " ".join(argv).encode() + b"\n\n")
            log.flush()
            try:
                with self.lock:
                    self.child = subprocess.Popen(  # rebind-ok: one child at a time
                        argv,
                        cwd=self.cfg.repo,
                        stdout=log,
                        stderr=subprocess.STDOUT,
                        start_new_session=True,
                        env=env,
                    )
                code = self.child.wait(timeout=self.cfg.job_timeout)
            except subprocess.TimeoutExpired:
                self.terminate_child()
                job.status = "failed"
                job.error = f"killed after {self.cfg.job_timeout}s"
                job.completed_at = time.time()
                return
            finally:
                with self.lock:
                    self.child = None

        if code != 0 or not out_path.is_file() or out_path.stat().st_size == 0:
            job.status = "failed"
            job.error = f"ltx-2-mlx exited {code}; see {log_path.name}"
            job.completed_at = time.time()
            return

        job.path = str(out_path)
        job.status = "completed"
        job.completed_at = time.time()
        self.prune()

    def build_argv(self, job: Job, out_path: Path) -> list[str]:
        argv = [
            self.cfg.bin,
            "generate",
            "--model",
            self.cfg.model_dir,
            "-p",
            job.prompt,
            "-W",
            str(job.width),
            "-H",
            str(job.height),
            "-f",
            str(job.frames),
            "--frame-rate",
            str(job.fps),
            "--low-ram",
            "-o",
            str(out_path),
        ]
        if self.cfg.mode_args:
            argv += self.cfg.mode_args
        if job.seed is not None:
            argv += ["--seed", str(job.seed)]
        if not job.audio:
            argv.append("--no-audio")
        return argv

    def terminate_child(self) -> None:
        with self.lock:
            child = self.child
        if child is not None and child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=30)
            except subprocess.TimeoutExpired:
                child.kill()

    def fail_in_flight(self, reason: str) -> None:
        with self.lock:
            job = self.jobs.get(self.running or "")
        if job is not None and job.status == "in_progress":
            job.status = "failed"
            job.error = reason
            job.completed_at = time.time()

    # ── memory guard ───────────────────────────────────────────────────────
    def wait_for_headroom(self) -> str | None:
        """Refuse (with the reason) unless mlx-serve holds nothing resident."""
        deadline = time.time() + self.cfg.mlxserve_grace_secs
        while True:
            resident = self.mlxserve_resident()
            if not resident:
                return None
            if time.time() >= deadline:
                return (
                    "refused: mlx-serve still holds "
                    + ", ".join(resident)
                    + f" resident; a video run needs that Metal memory. "
                    f"Waited {self.cfg.mlxserve_grace_secs}s for its idle eviction."
                )
            time.sleep(5)

    def mlxserve_resident(self) -> list[str]:
        """Models mlx-serve has loaded. Empty when it is down: nothing resident."""
        key = self.cfg.mlxserve_key
        headers = {"Authorization": f"Bearer {key}"} if key else {}
        req = urlrequest.Request(self.cfg.mlxserve_url + "/v1/models", headers=headers)
        try:
            with urlrequest.urlopen(req, timeout=5) as resp:
                data = json.load(resp).get("data", [])
        except (urlerror.URLError, OSError, ValueError):
            return []
        return [
            m.get("id", "?")
            for m in data
            if m.get("loaded") or m.get("state", "unloaded") != "unloaded"
        ]

    # ── retention ──────────────────────────────────────────────────────────
    def prune(self) -> None:
        cutoff = time.time() - self.cfg.retention_secs
        files = sorted(
            self.out_dir.glob("*.mp4"), key=lambda p: p.stat().st_mtime, reverse=True
        )
        for path in files[self.cfg.keep :]:
            path.unlink(missing_ok=True)
            path.with_suffix(".log").unlink(missing_ok=True)
        for path in files:
            if path.stat().st_mtime < cutoff:
                path.unlink(missing_ok=True)
                path.with_suffix(".log").unlink(missing_ok=True)

    def status(self) -> dict[str, Any]:
        with self.lock:
            return {
                "status": "ok",
                "model": self.cfg.model_label,
                "running": self.running,
                "queued": len(self.queue),
                "completed": sum(1 for j in self.jobs.values() if j.status == "completed"),
                "failed": sum(1 for j in self.jobs.values() if j.status == "failed"),
            }


# ── request parsing ────────────────────────────────────────────────────────
def parse_body(handler: BaseHTTPRequestHandler) -> dict[str, str]:
    length = int(handler.headers.get("Content-Length") or 0)
    if length > MAX_BODY_BYTES:
        raise Reject(413, "request_too_large", f"body over {MAX_BODY_BYTES} bytes")
    body = handler.rfile.read(length) if length else b""
    ctype = (handler.headers.get("Content-Type") or "").split(";")[0].strip().lower()

    if ctype == "multipart/form-data":
        match = re.search(r'boundary="?([^";]+)"?', handler.headers.get("Content-Type") or "")
        if not match:
            raise Reject(400, "invalid_request", "multipart without a boundary")
        fields = parse_multipart(body, match.group(1))
    elif ctype == "application/x-www-form-urlencoded":
        from urllib.parse import parse_qs

        fields = {k: v[0] for k, v in parse_qs(body.decode("utf-8", "replace")).items()}
    elif ctype in ("application/json", ""):
        try:
            raw = json.loads(body or b"{}")
        except ValueError:
            raise Reject(400, "invalid_json", "body is not JSON") from None
        if not isinstance(raw, dict):
            raise Reject(400, "invalid_request", "JSON body is not an object")
        fields = {k: str(v) for k, v in raw.items() if not isinstance(v, (dict, list))}
    else:
        raise Reject(415, "unsupported_media_type", f"cannot read {ctype}")

    if "input_reference" in fields:
        raise Reject(
            400, "unsupported_parameter", "image-to-video (input_reference) is not served"
        )
    return fields


def parse_multipart(body: bytes, boundary: str) -> dict[str, str]:
    fields: dict[str, str] = {}
    for part in body.split(b"--" + boundary.encode()):
        part = part.strip(b"\r\n")
        if not part or part == b"--":
            continue
        head, _, payload = part.partition(b"\r\n\r\n")
        name = None
        for line in head.split(b"\r\n"):
            if line[:20].lower().startswith(b"content-disposition"):
                found = re.search(rb'name="([^"]*)"', line)
                if found:
                    name = found.group(1).decode("utf-8", "replace")
        if name:
            fields[name] = payload.decode("utf-8", "replace")
    return fields


def child_path() -> str:
    """PATH for the run, with the Homebrew prefixes added.

    The CLI shells out to ffmpeg to mux video and audio, and neither a
    LaunchAgent nor an ssh-spawned shell has /opt/homebrew/bin on PATH — the
    diffusion runs to completion and the job then dies at the last step.
    """
    extra = ["/opt/homebrew/bin", "/usr/local/bin"]
    parts = (os.environ.get("PATH") or "").split(":")
    return ":".join(parts + [p for p in extra if p not in parts])


def to_int(value: str | None, default: int) -> int:
    if value is None or value == "":
        return default
    try:
        return int(float(value))
    except ValueError:
        raise Reject(400, "invalid_parameter", f"{value!r} is not a number") from None


def snap_frames(wanted: int, fps: int, max_frames: int) -> int:
    """LTX packs generate on 8n+1 frame counts; snap down to the nearest one."""
    if wanted < 1:
        raise Reject(400, "invalid_parameter", "clip must be at least one frame")
    frames = 8 * ((wanted - 1) // 8) + 1
    if frames > max_frames:
        raise Reject(
            400,
            "invalid_parameter",
            f"{wanted} frames exceeds this box's ceiling of {max_frames} "
            f"(about {max_frames / fps:.1f}s at {fps} fps); ask for less",
        )
    return frames


def parse_size(value: str | None, default: str, limit: int) -> tuple[int, int]:
    match = re.fullmatch(r"\s*(\d+)\s*[xX]\s*(\d+)\s*", value if value else default)
    if not match:
        raise Reject(400, "invalid_parameter", "size must look like 768x512")
    width, height = int(match.group(1)), int(match.group(2))
    for name, side in (("width", width), ("height", height)):
        if side % 32 or not 256 <= side <= limit:
            raise Reject(
                400,
                "invalid_parameter",
                f"{name} {side} must be a multiple of 32 between 256 and {limit}",
            )
    return width, height


# ── HTTP ───────────────────────────────────────────────────────────────────
class Handler(BaseHTTPRequestHandler):
    server_version = "ltx-serve"
    protocol_version = "HTTP/1.1"
    srv: LtxServer  # set by serve()

    def log_message(self, fmt: str, *args: Any) -> None:
        sys.stderr.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {fmt % args}\n")

    # -- helpers
    def authorized(self) -> bool:
        given = self.headers.get("Authorization", "")
        prefix = "Bearer "
        if not given.startswith(prefix):
            return False
        return hmac.compare_digest(given[len(prefix) :].strip(), self.srv.cfg.api_key)

    def send_json(
        self, code: int, payload: dict[str, Any], extra: dict[str, str] | None = None
    ) -> None:
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        for key, value in (extra or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def error(self, code: int, kind: str, message: str) -> None:
        self.send_json(code, {"error": {"message": message, "type": kind, "code": kind}})

    # -- routes
    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0].rstrip("/") or "/"
        if path == "/health":
            self.send_json(200, self.srv.status())
            return
        if not self.authorized():
            self.error(401, "authentication_error", "missing or invalid API key")
            return

        parts = [p for p in path.split("/") if p]
        if parts in ([], ["v1"], ["v1", "videos"]) and len(parts) <= 2:
            self.send_json(
                200,
                {
                    "object": "list",
                    "data": [
                        {
                            "id": self.srv.cfg.model_label,
                            "object": VIDEO_OBJECT,
                            "owned_by": "ltx-serve",
                            "status": "ready",
                        }
                    ],
                },
            )
            return

        if len(parts) >= 3 and parts[0] == "v1" and parts[1] == "videos":
            job = self.srv.jobs.get(parts[2])
            if job is None:
                self.error(404, "not_found", f"no video {parts[2]}")
                return
            if len(parts) == 4 and parts[3] == "content":
                self.send_content(job)
                return
            if len(parts) == 3:
                self.send_json(200, job.video_object())
                return
        self.error(404, "not_found", f"unknown endpoint {path}")

    def send_content(self, job: Job) -> None:
        if job.status != "completed" or not job.path:
            self.error(
                409 if job.status in ("queued", "in_progress") else 410,
                "video_not_ready",
                f"video is {job.status}" + (f": {job.error}" if job.error else ""),
            )
            return
        path = Path(job.path)
        if not path.is_file():
            self.error(410, "gone", "the mp4 is gone (pruned or the box restarted)")
            return
        body = path.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Length", str(len(body)))
        self.send_header(
            "Content-Disposition", f'attachment; filename="{path.name}"'
        )
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0].rstrip("/") or "/"
        if path not in ("/v1/videos", "/videos"):
            self.error(404, "not_found", f"unknown endpoint {path}")
            return
        if not self.authorized():
            self.error(401, "authentication_error", "missing or invalid API key")
            return
        try:
            fields = parse_body(self)
            job = self.make_job(fields)
            self.srv.submit(job)
        except Reject as rej:
            self.error(rej.args[0], rej.args[1], rej.args[2])
            return
        self.send_json(200, job.video_object())

    def make_job(self, fields: dict[str, str]) -> Job:
        prompt = (fields.get("prompt") or "").strip()
        if not prompt:
            raise Reject(400, "invalid_request", "prompt is required")
        if len(prompt) > 8000:
            raise Reject(400, "invalid_request", "prompt longer than 8000 characters")
        cfg = self.srv.cfg
        fps = to_int(fields.get("frame_rate") or fields.get("fps"), cfg.fps)
        if not 1 <= fps <= 60:
            raise Reject(400, "invalid_parameter", "fps must be between 1 and 60")
        width, height = parse_size(fields.get("size"), cfg.default_size, cfg.max_side)
        wanted = to_int(fields.get("frames"), 0)
        if not wanted:
            seconds = to_int(fields.get("seconds"), 0) or cfg.default_seconds
            if seconds < 1:
                raise Reject(400, "invalid_parameter", "seconds must be at least 1")
            wanted = int(round(seconds * fps))
        seed = to_int(fields.get("seed"), -1)
        return Job(
            id="vid_" + secrets.token_hex(8),
            prompt=prompt,
            width=width,
            height=height,
            frames=snap_frames(wanted, fps, cfg.max_frames),
            fps=fps,
            seed=seed if seed >= 0 else None,
            audio=str(fields.get("audio", "true")).lower() not in ("false", "0", "no"),
            model=fields.get("model") or cfg.model_label,
            created_at=time.time(),
        )


def read_api_key(path: Path) -> str:
    if not path.is_file():
        sys.exit(f"no API key at {path}: refusing to serve an unauthenticated port")
    key = path.read_text().strip()
    if len(key) < 16:
        sys.exit(f"{path} holds a key shorter than 16 characters")
    return key


def serve() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=11235)
    parser.add_argument("--api-key-file", default="~/.ltx-serve/api-key")
    parser.add_argument("--repo", default=".", help="mlx-learning checkout (cwd of the CLI)")
    parser.add_argument(
        "--bin", default="vendor/ltx-2-mlx/.venv/bin/ltx-2-mlx", help="ltx-2-mlx executable"
    )
    parser.add_argument("--model-dir", required=True, help="LTX pack directory")
    parser.add_argument("--model-label", default="ltx-2.5", help="model id reported to callers")
    parser.add_argument(
        "--mode-args",
        default="--dfr --detailing-lora models-ltx/Lightricks__LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler/ltx-2.5-22b-ic-lora-pixel-spatial-upscaler-x2-1.0.safetensors",
        help="generation mode flags, split on whitespace ('' for the CLI defaults)",
    )
    parser.add_argument("--out-dir", default="artifacts/ltx/served")
    parser.add_argument("--fps", type=int, default=24)
    parser.add_argument("--default-seconds", type=int, default=2)
    parser.add_argument("--default-size", default="768x512", help="used when size is omitted")
    parser.add_argument("--max-frames", type=int, default=145, help="measured ceiling on 32 GB")
    parser.add_argument("--max-side", type=int, default=1280)
    parser.add_argument(
        "--no-relax-gpu-watchdog",
        dest="relax_gpu_watchdog",
        action="store_false",
        help="don't set AGX_RELAX_CDM_CTXSTORE_TIMEOUT=1 for the run",
    )
    parser.add_argument("--max-queue", type=int, default=3)
    parser.add_argument("--job-timeout", type=int, default=3600)
    parser.add_argument("--keep", type=int, default=20, help="mp4s to keep")
    parser.add_argument("--retention-hours", type=float, default=24)
    parser.add_argument("--mlxserve-url", default="http://127.0.0.1:11234")
    parser.add_argument("--mlxserve-key-file", default="~/.mlx-serve/api-key")
    parser.add_argument(
        "--mlxserve-grace-secs",
        type=int,
        default=120,
        help="how long a job waits for mlx-serve's idle eviction before refusing",
    )
    args = parser.parse_args()

    args.api_key = read_api_key(Path(args.api_key_file).expanduser())
    mlxserve_key_file = Path(args.mlxserve_key_file).expanduser()
    args.mlxserve_key = (
        mlxserve_key_file.read_text().strip() if mlxserve_key_file.is_file() else ""
    )
    args.mode_args = args.mode_args.split()
    args.retention_secs = args.retention_hours * 3600

    for path, label in ((Path(args.bin), "ltx-2-mlx"), (Path(args.model_dir), "model dir")):
        if not path.expanduser().exists():
            sys.exit(f"{label} not found at {path}")

    if shutil.which("ffmpeg", path=child_path()) is None:
        sys.exit(
            "ffmpeg is not on PATH — the CLI needs it to mux the audio track. Install: brew install ffmpeg"
        )

    srv = LtxServer(args)
    handler = type("BoundHandler", (Handler,), {"srv": srv})
    httpd = ThreadingHTTPServer((args.host, args.port), handler)
    threading.Thread(target=srv.worker, daemon=True).start()

    def stop(_signum: int, _frame: FrameType | None) -> None:
        srv.stopping.set()
        srv.terminate_child()
        threading.Thread(target=httpd.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    print(
        f"ltx-serve on {args.host}:{args.port} — {srv.cfg.model_label}, "
        f"max {args.max_frames} frames, queue {args.max_queue}, out {args.out_dir}",
        flush=True,
    )
    httpd.serve_forever()


if __name__ == "__main__":
    serve()
