# Serving

Operational detail for the five server stacks. Speed comparisons are in
[performance.md](./performance.md); what to serve is in [models.md](./models.md).

| Server               | Start               | Endpoint                                      | Purpose |
|----------------------|---------------------|-----------------------------------------------|---------|
| omlx                 | `make omlx-start`   | `http://127.0.0.1:8000/v1`                    | **Default.** All model classes: chat, VLM, embeddings, rerank, audio |
| vllm-mlx             | `make vllm-start`   | `http://127.0.0.1:8000/v1`                    | Alternative engine; at parity with omlx since 0.5.4rc1 |
| stable-diffusion.cpp | `make sd-start`     | `http://127.0.0.1:7860/v1/images/generations` | Text-to-image (FLUX.2 Klein 4B). Not installed on the M2 Pro since 2026-12-07 |
| mlx-serve            | `make mlxserve-start` | `http://127.0.0.1:11234/v1`                 | Image and music generation (M2 Pro; LaunchAgent, key required) — [below](#mlx-serve-image-video-music) |
| mlx_lm.server        | `make server-start` | `http://127.0.0.1:5001/v1`                    | Legacy, single-model, testing only |
| ltx-serve            | `make ltxs-start`   | `http://127.0.0.1:11235/v1/videos`            | Text-to-video (LTX-2.5) over HTTP — the CLI behind an API, [below](#ltx-serve-video-over-http-11235) |
| mineru-api           | `make mineru-start` | `http://127.0.0.1:11236/file_parse`           | PDF / Office → Markdown for OpenMAIC (M5 Max, no auth) — [below](#mineru-pdf--markdown-for-openmaic-11236) |

omlx and vllm-mlx both bind `:8000` — stop one before starting the other.

Video runs through the **ltx-2-mlx** CLI (`make ltx-generate`); ltx-serve wraps that CLI, it is not another engine.

## omlx

Endpoints on `:8000`: `/v1/chat/completions`, `/v1/completions`, `/v1/models`,
`/v1/embeddings`, `/v1/rerank`, `/v1/responses`, `/v1/audio/{speech,transcriptions,voices}`,
`/v1/messages`, `/v1/mcp/*`, plus an `/admin` UI.

```bash
brew tap jundot/omlx https://github.com/jundot/omlx
brew trust jundot/omlx           # newer Homebrew refuses untrusted third-party taps
brew install omlx
brew services start omlx         # run as a background service (auto-restarts)

brew update && brew upgrade omlx
make omlx-restart                # REQUIRED after upgrade — see below
```

### The live config is `~/.omlx/settings.json`, not the Makefile

On these machines omlx runs as a Homebrew LaunchAgent whose `ProgramArguments`
are just `omlx serve` with **no flags**, so every effective setting — host, port,
model dir, memory guard, cache, sampling — comes from `~/.omlx/settings.json`.

**But per-model config is not in that file.** `~/.omlx/` holds three, all read
at startup only — every edit needs `make omlx-restart`:

| File | Holds |
|------|-------|
| `settings.json` | server-wide: host/port, `model_dirs`, memory guard, cache, sampling, `model_fallback`, `hide_helper_models` |
| `model_settings.json` | **per-model**: `is_default`, `is_pinned`, `ttl_seconds`, `turboquant_kv_*`, `reasoning_parser`, per-model sampling |
| `model_profiles.json` | **named profiles** exposed as `{model}:{api_name}` |

⚠️ **A per-model key missing from `settings.json` is not evidence it is unset.**
That mistake put a wrong "the TTLs are not in force" note in
[models.md](./models.md) from 2026-08-22 to 2026-08-25.

`make/omlx.mk`'s `OMLX_EXTRA_ARGS` documents the intended configuration but only
applies to the nohup source-install fallback (`OMLX_FORCE_NOHUP=1`). **To change
live behaviour: edit `~/.omlx/settings.json`, then `make omlx-restart`.**
(The M2 Pro's `settings.json` uses tier `custom` with an 8 GB ceiling since 2026-12-09 — 10 GB from 2026-12-06 —
so that mlx-serve can have 19 GB of the 27 GB wired limit; it was 30 GB while the box served chat.)

⚠️ **Running a second `omlx serve` with flags writes them back into this file.** An isolated
test instance (`omlx serve --host 127.0.0.1 --port 8099 --base-path ~/.omlx`, 2026-12-06)
rewrote `server.host` and `server.port` in `settings.json` — and dropped
`qwen4_gdn_decode_wide_proj` and added default keys — so the brew service would have come back
bound to `127.0.0.1:8099`. Back the file up first, and restore it from the backup before
restarting the real service rather than reusing the rewritten one. A test instance also shares
`~/.omlx/cache` and `logs/` with the real one, so it reads and writes the same KV cache.

The Makefile targets are thin wrappers: `scripts/omlx.sh` owns all of omlx's
real logic, while the other three stacks (vllm-mlx, stable-diffusion.cpp,
`mlx_lm.server`) are plain nohup + PID-file management inside their own
`make/*.mk`.

`scripts/omlx.sh` is brew-aware: it delegates
start/stop/restart to `brew services` when omlx is Homebrew-managed (which owns
`:8000` via KeepAlive), polls `/v1/models` until healthy, and force-recovers from
an orphaned `omlx-server` that survives a `brew services restart`.

### ⚠️ `brew upgrade omlx` does NOT restart the running server

It deletes the old Cellar directory while the LaunchAgent keeps serving from the
now-missing path — KeepAlive doesn't notice. Symptom: endpoints whose
dependencies only exist in the *new* build start returning 500, and tracebacks
print file paths for a version that is no longer on disk, **with no source lines**.

Always `make omlx-restart` after upgrading, then confirm freshness:

```bash
ps -axo pid,etime,comm | grep omlx-server        # etime must be small
lsof -p "$(pgrep -f omlx-server | head -1)" | grep -o '/opt/homebrew/Cellar/omlx/[^/]*' | sort -u
```

The audio/embedding deps (`mlx_audio`, `mlx_embeddings`) ship **inside the
Homebrew build** — 0.4.4 lacked them, 0.5.4rc1 has them. If those endpoints 500
with `No module named 'mlx_audio.tts.models'`, do **not** `pip install`; you are
running a stale server.

### Letting clients choose behaviour

omlx offers two ways to expose a capability and let the caller decide whether to
use it. They differ in what the client has to know.

**1. Request parameters** — for clients you control. `ChatCompletionRequest`
accepts `thinking_budget`, `chat_template_kwargs`, `guided_grammar`,
`structured_outputs`, `specprefill*` and the full sampling set. Per-model server
settings act as defaults that these override.

**2. Exposed profiles** — for clients that only know how to pick a model name
(Codex CLI, Qwen Code, IDE plugins). A named profile marked `expose_as_model`
is advertised in `/v1/models` as its own ID, `{base_model}:{api_name}`.

Profiles live in `~/.omlx/model_profiles.json`, read at startup. The admin API
(`POST /admin/api/models/{id}/profiles`) requires admin auth; writing the file
directly and restarting does not.

```json
{
  "version": 1,
  "profiles": {
    "mlx-community__Qwen3.6-35B-A3B-nvfp4": {
      "fast": {
        "name": "fast",
        "display_name": "Fast (no thinking)",
        "api_name": "fast",
        "description": "Thinking disabled for latency-sensitive callers.",
        "settings": { "enable_thinking": false },
        "expose_as_model": true
      }
    }
  }
}
```

After `make omlx-restart`, `mlx-community__Qwen3.6-35B-A3B-nvfp4:fast` is
selectable like any other model. Measured on the M2 Pro, same prompt
("What is 17*23? Reply with just the number."):

| model ID | generated | `content` | `reasoning_content` | wall |
|---|---:|---|---|---:|
| `…-nvfp4` | 256 tok | `391` | 664 chars | 4.87 s |
| `…-nvfp4:fast` | 3 tok | `391` | — | **0.41 s** |

Same answer, 12× faster. The profile reuses the base model's loaded engine — a
cold 19 GB load would take 15–20 s, so 0.41 s confirms no reload.

**Ornith 1.5 has the same profile** (added 2026-08-25, when it became the
default). Functional check, not a benchmark — same prompt, warm engine:
59 output tokens / 1.22 s on the base ID, **3 tokens / 0.37 s on `:fast`**, with
`model_load_duration: null` confirming the profile did not reload the engine.

⚠️ **`:fast` trades correctness for latency, and it is not subtle.** On a
multi-step trick question ("17 sheep, all but 9 die, then he buys twice as many
as remain") the base ID reasons and answers 27; `:fast` emits a single token and
answers 9. Point latency-sensitive callers at `:fast` for classification,
extraction and formatting — **not** as a general chat entry point.

**Which fields cost a reload.** `omlx/model_profiles.py` splits settings in two:

- `UNIVERSAL_PROFILE_FIELDS` (19) — applied as a request-time overlay, **no
  reload**: `temperature`, `top_p`/`top_k`/`min_p`, the penalties,
  `enable_thinking`, `preserve_thinking`, `thinking_budget_*`,
  `reasoning_parser`, `guided_grammar*`, `chat_template_kwargs`,
  `forced_ct_kwargs`, `max_context_window`, `max_tokens`, `force_sampling`,
  `max_tool_result_tokens`.
- `MODEL_SPECIFIC_PROFILE_FIELDS` (28) — engine-construction fields that trigger
  a **transient engine variant reload**: `turboquant_kv_*`, `mtp_*`,
  `vlm_mtp_*`, `dflash_*`, `specprefill_*`, `index_cache_freq`.

So thinking toggles are free to switch; TurboQuant KV and MTP are not.

### Defaults, pinning and fallback are three different flags

Verified on M2 Pro / omlx 0.6.3rc2, 2026-08-25, when Ornith 1.5 was made the
default. They sound interchangeable and are not:

| Flag | Where | What it actually does |
|------|-------|-----------------------|
| `is_default` | `model_settings.json`, per model | Only one model may hold it (omlx clears the others on write). Declares the default — logged as `Default model: …` at startup. **Does not preload.** |
| `is_pinned` | `model_settings.json`, per model | `preload_pinned_models()` at startup, and `# Never evict if True` in `engine_pool.py`. This is the one that means *resident*. |
| `model_fallback` | `settings.json`, server-wide | Whether an unknown model name falls back to the default instead of 404ing. |

**`is_default` alone has almost no effect path.** `model` is a required field on
`/v1/chat/completions` (omitting it is a 422, not a fallback), so with
`model_fallback: false` the default is only ever a log line. Turn the fallback on
and it starts serving unknown names.

⚠️ **A fallback response echoes back the name you asked for, not the model that
served it.** Measured: `{"model": "does-not-exist"}` → HTTP 200, `{"model":
"does-not-exist"}` in the response, while only the server log says
`falling back to default model 'ornith-…'`. Nothing in the response body
distinguishes a fallback from a real hit, so **set `model_fallback: false`
before any benchmark run** (hard rule 9 in [AGENTS.md](../AGENTS.md)) —
otherwise a typo'd model name silently produces numbers for a different model.

**Do not pin the 19 GB chat model on a 32 GB box.** Pinned + Gemma 4 is
18.4 + 15 = 33.4 GB against a 30 GB ceiling, and since pinned entries are never
evicted the VLM request fails instead of swapping. Left unpinned, the M2 Pro's
default costs ~11 s to page back in after something displaces it — the right
trade here.

### Enabling MTP speculative decoding

**Read hard rule 2 in [AGENTS.md](../AGENTS.md) first** — whether this is a win
depends on the machine, the model and the workload, and it ranges from −12% to
+98%. The mechanics:

`vlm_mtp_enabled` is a **per-model** setting living in
`~/.omlx/model_settings.json`. It is not a key in `settings.json`, and setting it
in the Makefile does nothing.

```jsonc
// ~/.omlx/model_settings.json — create it if absent, then `make omlx-restart`
{
  "version": 1,
  "models": {
    "<model-slug>": {
      "vlm_mtp_enabled": true,
      "vlm_mtp_draft_model": "<drafter-slug>"
    }
  }
}
```

`vlm_mtp_draft_model` takes a **model slug** (the `models/` dir name), resolved
against omlx's discovered models. Deleting the file and restarting reverts.

`PUT /admin/api/models/{id}/settings` sets the same thing over HTTP, but requires
admin auth — it returns 401 unauthenticated, so the file is the scriptable path.

**Always verify it actually armed.** Drafter attachment is *fail-soft*: if the
drafter fails to load, omlx logs a warning and serves bare, so a benchmark would
silently measure the baseline twice. After restart, confirm both:

```bash
make omlx-logs | grep -E "VLM MTP enabled|vlm_mtp stats"
# VLM MTP enabled for <model>, drafter=<drafter-id>
# vlm_mtp stats: ... accepted=715/927 (77.1%) tokens_per_round=3.31 block_size=4
```

That `tokens_per_round` is the number to compare against the model's break-even
in [the table in performance.md](./performance.md#speculative-decoding-the-break-even-table)
— it is the only way to know whether the feature is paying for itself.

**Conflicts.** omlx rejects `vlm_mtp_enabled` combined with `dflash_enabled`,
`specprefill_enabled`, `mtp_enabled` or `turboquant_kv_enabled`, and with any
processor-backed setting (`repetition_penalty` ≠ 1.0, `presence_penalty` ≠ 0.0,
`thinking_budget_enabled`, `guided_grammar_enabled`) — those need per-request
logits processors that the vlm_mtp decode path never applies, so the toggle would
silently no-op. Neither model on the M5 enables TurboQuant KV, so that particular
conflict does not arise there.

**Locking a setting against clients.** `forced_ct_kwargs` is a per-model list of
`chat_template_kwargs` keys the client **cannot** override. The precedence chain
(`model_settings.py::merge_chat_template_kwargs`), lowest to highest:

1. `settings.chat_template_kwargs`
2. the dedicated `enable_thinking` / `preserve_thinking` toggles
3. per-request `chat_template_kwargs` — *except* keys in `forced_ct_kwargs`
4. thinking-budget activation, when `enable_thinking` is still unset
5. the model's preserve-thinking default

That makes each key individually either a default (client may override) or a
lock (client may not).

### Thinking control

The deployed Qwen3.6 MoE is a reasoning model. Thinking is **on by default** and
the trace is returned in a separate `reasoning_content` field, not in `content`.

| request | generated | `content` | `reasoning_content` |
|---|---:|---|---|
| default | 300 tok | `391` | present |
| `chat_template_kwargs: {"enable_thinking": false}` | 3 tok | `391` | absent |
| `thinking_budget: 0` | 5 tok | `391` | absent |
| `thinking_budget: 128` | 132 tok | `391` | present |

> ⚠️ **Do not use a small `thinking_budget`, and do not judge a reasoning model
> by a low `max_tokens`.** Truncating mid-thought leaves the `<think>` block
> unclosed, so the parser cannot split it and the partial reasoning **spills
> into `content`**. Measured: `thinking_budget: 32` returned
> `'- Constraint: "Reply with just the number."'` as the answer — and generated
> *more* tokens (275) than `thinking_budget: 128` (132), having fallen into a
> repetition loop. 128 and up behave correctly. To switch thinking off, use
> `enable_thinking: false`, never a tiny budget.

**New models rarely need configuration for this.** `<think>` stripping is done
by `omlx/adapter/output_parser.py`, which detects the protocol per model family
(Harmony sessions, DeepSeek V4, Cohere2 MoE, MiniMax's `<mm:think>` normalized
to `<think>`, …). Tool-call parsers are auto-detected too — the log line
`VLM tool calling enabled: parser=qwen3_coder` comes from a model whose settings
are `{}`. The `reasoning_parser` setting is **not** the think-stripper: it is
only used to build xgrammar structural tags (`server.py::_patch_output_format`),
i.e. when structured output and reasoning are combined. Per-model config is
needed only for non-default behaviour, engine-level features, or that
structured-output-plus-reasoning case.

### Memory tuning

- **System**: `make optimize-system` raises `iogpu.wired_limit_mb` to 30720.
  **macOS resets this on every reboot** — re-run after each boot, or omlx clamps
  to the kernel value and logs `Metal cap (…) is below the oMLX static ceiling (…)`.
  Effective ceiling = `min(omlx ceiling, iogpu cap) − hot_cache_max_size`.
  (The M5 box is currently set to 26000.)
- **omlx flags** (`make/omlx.mk`, `OMLX_EXTRA_ARGS` — nohup fallback only; the LaunchAgent ignores them, see above):
  - `--memory-guard aggressive` — use most of memory for throughput, with a guard
    reserve. omlx 0.4.x **removed `--max-process-memory`**; use
    `--memory-guard {safe,balanced,aggressive}` or `--memory-guard-gb N` for a
    hard ceiling. `aggressive` preserves the old 90% intent.
  - `--hot-cache-max-size 4GB` — prefix caching; near-zero latency on repeated
    prompts (up to 6.4× on long-context repeats).
  - `--max-concurrent-requests 2` — reduces memory fragmentation.
  - `--initial-cache-blocks 1024` — pre-allocates KV cache to avoid allocation locks.

## vllm-mlx

A vLLM-style OpenAI-compatible server with a native MLX backend (PyPI, by
waybarrios). Kept as an alternative engine — see [performance.md](./performance.md)
for why it is no longer a throughput upgrade on the M2 Pro.

```bash
uv tool install vllm-mlx     # ~2.5 GB; pulls in PyTorch
make omlx-stop               # free port 8000
make vllm-start
make vllm-bench
```

Flag mapping from omlx:

| omlx | vllm-mlx |
|------|----------|
| `--memory-guard aggressive` (was `--max-process-memory 90%`) | `--gpu-memory-utilization 0.90` |
| `--hot-cache-max-size 4GB` | `--cache-memory-mb 4096` |
| `--max-concurrent-requests 2` | `--max-num-seqs 2` |
| `--initial-cache-blocks 1024` | `--use-paged-cache --max-cache-blocks 1024` |

`make vllm-bench` passes `--no-unload` because vllm-mlx has no per-model unload
endpoint.

## stable-diffusion.cpp

FLUX.2 Klein 4B distilled, text-to-image, on `:7860` via the OpenAI
`/v1/images/generations` shape — chosen so it coexists with omlx on 8000.
**Its binaries and weights were removed from the M2 Pro on 2026-12-07**: mlx-serve runs the same model 1.9× faster
([performance.md](./performance.md#generation-workloads-on-the-m2-pro)). The targets below reinstall it.

```bash
make sd-install           # macOS ARM64 binary -> bin/
make sd-model-download    # diffusion model + VAE + Qwen3-4B encoder -> models-sd/
make sd-start
```

Needs three files, not one: FLUX.2 uses an **LLM** (Qwen3-4B) as its text
encoder rather than CLIP/T5. The distilled model requires `--cfg-scale 1.0
--steps 4` (set in `make/sd.mk` as `SD_EXTRA_ARGS`).

## Who can reach the servers (M2 Pro)

**Tailnet peers and this Mac only — never the LAN.** Set up 2026-12-07 and checked from every local address
(loopback, the Wi-Fi LAN address, OrbStack's bridge, the Tailscale address):

| Server | How it listens | LAN | Tailnet | Local |
|---|---|---|---|---|
| omlx `:8000` | `server.host` in `~/.omlx/settings.json` = `<tailscale-ip>,127.0.0.1` | refused | ✅ | ✅ |
| mlx-serve `:11234` | `127.0.0.1` only, plus `make mlxserve-tailnet` (Tailscale Serve TCP forward); API key required everywhere | refused | ✅ | ✅ |

- **Why binding the Tailscale address is enough for omlx**: macOS runs the strong host model here
  (`sysctl net.inet.ip.check_interface` = 1), so a LAN packet addressed to the Tailscale IP is dropped.
- **Keep the Tailscale address first in `server.host`.** omlx skips a *later* address that is not up yet and
  never retries, which would leave the tailnet without omlx after a reboot. Listed first, a missing address makes
  startup fail and the LaunchAgent (`KeepAlive`) retries until Tailscale is up.
- **mlx-serve cannot do the same**: `--host` takes one address, so it stays on loopback and Tailscale forwards
  to it. Forwarded requests arrive from `127.0.0.1`, which is why mlx-serve runs with `--api-key-strict`: without
  it the key is waived for loopback, and through the forward that means the whole tailnet. Do not use the same
  forward for omlx, whose auth checks trust loopback binds.
- `make mlxserve-status` reports whether the forward is on; `make mlxserve-tailnet-off` removes it.

## mlx-serve (image, video, music)

[ddalcu/mlx-serve](https://github.com/ddalcu/mlx-serve) (MIT) is a prebuilt Zig/MLX server
with the media endpoints omlx lacks. Installed on the M2 Pro on 2026-12-06, from its own
Homebrew tap (a third-party tap: brew may ask you to `brew trust ddalcu/mlx-serve` first):

```bash
make mlxserve-install                                   # brew tap + install (prebuilt, ~300 MB)
make mlxserve-pull MLXS_REPO=ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit
make mlxserve-start                                     # load the LaunchAgent (127.0.0.1:11234), models load on demand
make mlxserve-status                                    # LaunchAgent or ad hoc, GPU ceiling, models, tailnet forward
```

| Endpoint | Models (pulled on the M2 Pro) | Request |
|---|---|---|
| `POST /v1/images/generations` | `ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit` (FLUX.2-klein-4B removed 2026-12-09) | OpenAI shape: `model`, `prompt`, `size` (`"1024x1024"`), `seed`, `steps` (0 = model default) → `data[0].b64_json` |
| `POST /v1/audio/music-generations` | `ddalcu/ACE-Step-1.5-XL-Turbo-MLX-Serve-8bit` | `model`, `prompt` (style), `lyrics` (`[verse]`/`[chorus]` tags) or `instrumental: true`, `vocal_language`, `duration_seconds` (10–600), `seed` → raw WAV |
| `POST /v1/video/generations` | none on the M2 Pro (see below) | `model`, `prompt`, `width`, `height`, `num_frames`, `steps`, `seed` → base64 `rgb8` frames in `data`, `pcm_s16le` in `audio_data` — **mux them yourself** (ffmpeg) |

What to know before relying on it:

- **Bind address.** Its own default is `0.0.0.0`, and `--host` takes a single address. The service binds
  `127.0.0.1`; tailnet peers reach it through a Tailscale Serve TCP forward, `make mlxserve-tailnet`
  (`tailscale serve --bg --tcp=11234 tcp://127.0.0.1:11234`), which Tailscale keeps across restarts and the LAN
  cannot use. See
  [Who can reach the servers](#who-can-reach-the-servers-m2-pro).
- **Its own model store.** `~/.mlx-serve/models/<org>/<repo>`, not `models/`, so omlx never
  tries to classify image or video packs. `mlx-serve list` shows what is on disk.
- **Memory is shared with omlx.** Both draw on the same 27 GB GPU wired limit. omlx is capped
  at 8 GB (`memory_guard_custom_ceiling_gb` in `~/.omlx/settings.json`, since 2026-12-09; 10 GB before) and
  mlx-serve plans within 19 GiB (`--gpu-ceiling-gib`) with one resident model
  (`--max-resident-models 1`, `--idle-evict-secs 900`). 19 is set by Qwen-Image-2.1 (15.8 GB
  resident): at 17 its preflight refuses it (`needs ~18.8 GB free (15.8 GB for the model plus headroom for
  warmup buffers)`), at 15 the registry does. Keep the two ceilings summing to ≤ 27 GB, and change the
  service's value in the homelab playbook (`mlxs_gpu_ceiling_gib`) — `MLXS_GPU_CEILING_GIB` only sets the ad-hoc copy.
- **Its video endpoint does not fit.** mlx-serve's LTX-2.5 needs ~25.6 GB resident and ~29.7 GB free, which this
  32 GB machine cannot provide even with omlx stopped. Video runs through ltx-2-mlx instead ([below](#ltx-2-mlx-video-cli)).
- **A LaunchAgent, managed from the homelab repo** (since 2026-12-07). `com.meirongdev.mlx-serve` (`KeepAlive`)
  is written by `cd macbook/ansible && just mlx-serve`, which also puts the API key from Vault in
  `~/.mlx-serve/api-key` (0600; the gateway's `m2/*` aliases use the same key). Every request needs
  `Authorization: Bearer <key>`, loopback included. `make mlxserve-start` / `mlxserve-stop` load and unload that
  LaunchAgent (a plain `kill` is undone by `KeepAlive`); unloaded, it comes back at the next login. Its log is
  `~/.local/var/log/mlx-serve.log` (`make mlxserve-logs`). After `brew upgrade ddalcu/mlx-serve/mlx-serve`, re-run
  `just mlx-serve`: it restarts the service when the running binary is not the installed one. Without the plist,
  the make targets run an ad-hoc copy under `nohup` (`mlx-serve.pid` / `mlx-serve.log` at the repo root), with the
  same key and `--api-key-strict`.
- **It could serve the speech models too, but not the callers.** mlx-serve also runs Qwen3-TTS, Ming-3.0-tts,
  Qwen3-ASR and Qwen3-Embedding, but `/v1/audio/transcriptions` takes WAV only and `/v1/audio/speech` answers WAV
  only (Qwen3-TTS ignores `response_format: "mp3"`, Ming rejects it). The homelab sends mp3 to ASR and asks TTS for
  mp3, so those models stay on omlx. [Report](./benchmarks/m2pro-omlx-vs-mlxserve-speech-20261207.md)
- **No neural accelerators on the M2 Pro.** Its `--w8a8` int8 path and the int8 attention
  kernels need an M5-class GPU and stay off here; diffusion runs on the plain GPU path.

## ltx-2-mlx (video CLI)

[dgrauet/ltx-2-mlx](https://github.com/dgrauet/ltx-2-mlx) (MIT; weights under the LTX-2.x Community License) is a
pure-MLX port of LTX-2.3 / 2.5. It is a CLI, not a server — no port, no API. It is the one video path that fits
a 32 GB Mac, because `--low-ram` maps the transformer's safetensors and streams it block by block instead of
holding 20 GB resident. Installed on the M2 Pro on 2026-12-09, pinned by `LTX_REF` in `make/ltx.mk`:

```bash
make ltx-install                  # clone into vendor/ltx-2-mlx at LTX_REF, uv sync (runtime only)
make ltx-model-download          # ~70 GB q8 pack + the detailing IC-LoRA into models-ltx/
make ltx-generate PROMPT="..."     # --dfr, 768x512, 49 frames, --low-ram -> artifacts/ltx/
```

- **Gated downloads.** `dgrauet/ltx-2.5-mlx-q8` and `Lightricks/LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler` both
  need the licence accepted on the model page, and a token that may read gated repos: a fine-grained token with no
  scopes gets a 403 even after accepting. An `HF_TOKEN` in the environment overrides `hf auth login`, so a stale
  one gives a 401 however fresh the login is.
- **Weights in `models-ltx/`, not `models/`.** omlx scans `models/` and would try to classify the pack.
- **Memory.** A run peaks at ~15 GB of Metal memory, outside both servers' budgets: it fits beside omlx's 8 GB cap,
  not beside a model mlx-serve holds resident (Qwen-Image-2.1 is 15.8 GB). Start it once mlx-serve has evicted
  (900 s idle) or after `make mlxserve-stop`.
- **Length.** One generation tops out near 6 s on 32 GB (`-f` up to ~145 frames at 24 fps); `extend` re-decodes
  the whole clip every time and drifts, so longer videos are stitched from shots. Short prompts drift between
  lengths too — `ltx-2-mlx enhance` rewrites a prompt with the Gemma text tower.
- **Faster mode.** `LTX2_COMPUTE_DTYPE=float16 make ltx-generate LTX_MODE_ARGS=--distilled` is 2.2× faster than
  the `--dfr` default (~48 s of compute per second of video against ~107) at the same ~15 GB peak, with slightly
  less crisp detail; it held up on 2D anime-style prompts. `--one-stage` and `--two-stage` have not been measured
  here ([performance.md](./performance.md#generation-workloads-on-the-m2-pro)).
- **Animation with a recurring character.** Draw the character sheet first (Qwen-Image-2.1 on mlx-serve), then
  anchor each shot on it: `LTX_MODE_ARGS="--distilled --image sheet.png 0 1.0"`. A start and an end `--image`
  (`0` and `last`) interpolate between two key poses. Not measured here: the author puts an anchor at ~7 s extra on
  `--dfr`. Run the images first and let mlx-serve evict before the video, because the two ~15 GB peaks do not fit
  together. Smaller text-to-video models, all untested here, are listed in
  [models-m2pro.md](./models-m2pro.md#video--ltx-2-mlx-cli-not-a-server).

## ltx-serve (video over HTTP, `:11235`)

The CLI has no port, so `src/mlx_learning/ltx_serve.py` wraps it in the three endpoints LiteLLM's `/v1/videos`
already speaks. That is what the homelab gateway calls for its `m2/ltx-2.5-22b-q8` alias (2026-12-09):

| Endpoint | Shape |
|---|---|
| `POST /v1/videos` | multipart / urlencoded / JSON — `prompt` (required), `seconds` (default 2), `size` (default `768x512`), `seed`, `audio` → `{"id":"vid_…","object":"video","status":"queued",…}` |
| `GET /v1/videos/<id>` | the same object, `status` moving `queued` → `in_progress` → `completed` \| `failed` |
| `GET /v1/videos/<id>/content` | the mp4 (H.264 + AAC) |
| `GET /health` | queue depth and what is running — the only path without a key |

```bash
make ltxs-start        # ad-hoc on 127.0.0.1:11235 (the LaunchAgent is the service the gateway calls)
make ltxs-tailnet      # tailscale serve --tcp=11235 — the LAN cannot reach it
make ltxs-status
```

- **Async is the only shape.** 216 s for 2 s of video, 618 s for 5.7 s
  ([performance.md](./performance.md#generation-workloads-on-the-m2-pro)). `llm.meirong.dev` carries Cloudflare's
  100 s origin timeout, so a caller that waits synchronously gets a 524; it has to poll.
- **The key is required on loopback too** (`~/.ltx-serve/api-key`, 0600; value = Vault `secret/homelab/ltx-serve`).
  A connection forwarded by `tailscale serve` arrives looking local, so an open loopback would open the tailnet.
- **One job at a time**; a fourth concurrent request is a 429. Before a run it waits up to 120 s for mlx-serve to
  evict its resident model and then fails the job with the reason, rather than over-committing the 27 GB wired limit.
- **It sets `AGX_RELAX_CDM_CTXSTORE_TIMEOUT=1` for the run.** Without it the macOS GPU watchdog kills sustained
  Metal work while the display is awake (macOS 26.x + MLX 0.31.x, [mlx#3267](https://github.com/ml-explore/mlx/issues/3267)),
  and this box keeps its display awake for `displaysleep`. `--no-relax-gpu-watchdog` turns the variable off.
- **ffmpeg has to be on the run's PATH.** The CLI muxes with it as the last step, and neither a LaunchAgent nor an
  ssh-spawned shell carries `/opt/homebrew/bin` — the diffusion finishes and the job then dies. The service adds the
  Homebrew prefixes itself and refuses to start when ffmpeg is missing.
- **Outputs are kept 24 h and 20 files** under `artifacts/ltx/served/`, one `.log` per job beside the mp4
  (per-forward timings, the mode banner). Asking for a pruned one is a 410.

## MinerU (PDF → Markdown for OpenMAIC, `:11236`)

**MinerU 3.4.5** (pinned) on the **M5 Max**, installed 2026-12-13 for the homelab's OpenMAIC. OpenMAIC's
self-hosted MinerU provider posts a multipart request to `<base-url>/file_parse` (per
[OpenMAIC PR #191](https://github.com/THU-MAIC/OpenMAIC/pull/191) — not confirmed merged, check the deployed
version). `mineru-api` is the server that endpoint belongs to.

```bash
make mineru-install          # vendor/mineru/.venv, mineru[core,mlx]==3.4.5 + six (Python 3.13)
make mineru-model-download   # pipeline + VLM weights into the HF cache, writes vendor/mineru/mineru.json
make mineru-agent-install    # the service: LaunchAgent, starts at login, restarts on a crash
make mineru-start            # ad-hoc instead, 127.0.0.1:11236 (refuses while the agent holds the port)
make mineru-tailnet          # tailscale serve --tcp=11236 — only after deciding on the no-auth point below
make mineru-parse FILE=x.pdf # ad-hoc parse through the running API -> artifacts/mineru/
```

```bash
curl -F "files=@doc.pdf;type=application/pdf" --form-string backend=hybrid-engine \
     http://127.0.0.1:11236/file_parse      # -> {"results": {"doc": {"md_content": "..."}}, ...}
```

- **There is no authentication.** `mineru-api` has no key or token option, so anyone who can reach the port can
  upload files and use the GPU. It binds loopback only; the tailnet forward is a deliberate, separate step
  (`make mineru-tailnet`), and nothing here puts it on the LAN. Never bind `0.0.0.0`.
- **`:8000` is omlx's.** `mineru-api` defaults to it; the targets pass `--port 11236` (next to mlx-serve `:11234`
  and ltx-serve `:11235`).
- **Concurrency is fixed at 1 on macOS** (`max_concurrent_requests: 1` in `/health`, the env override is ignored).
  `/file_parse` is synchronous, so a second request waits behind the first and the caller's HTTP timeout has to cover
  the queue. `POST /tasks` + `GET /tasks/<id>` + `GET /tasks/<id>/result` is the async shape.
- **Backend is `hybrid-engine`** (pipeline models + the MinerU2.5 VLM); the log line `Using mlx-engine as the
  inference engine for VLM` confirms the VLM runs on MLX. `--enable-vlm-preload true` loads it at startup so the
  first request does not.
- **`six` is a missing dependency of 3.4.5.** Without it every parse is a 409 whose message blames `torch`
  (`hybrid-mlx-engine requires local pipeline dependencies`) — the real `ModuleNotFoundError: six` is only in the
  server log. `make mineru-install` adds it.
- **Weights:** `opendatalab/PDF-Extract-Kit-1.0` 2.5 GB and `opendatalab/MinerU2.5-Pro-2605-1.2B` 2.2 GB, in
  `~/.cache/huggingface/hub/`. `MINERU_TOOLS_CONFIG_JSON` points at `vendor/mineru/mineru.json`, so `~/mineru.json`
  is never read or written.
- **Task output** under `vendor/mineru/output/` is purged after `MINERU_RETENTION` (3600 s).
- **It runs as a LaunchAgent, `com.meirongdev.mineru-api`** (2026-12-13): `make mineru-agent-install` renders
  `scripts/launchd/com.meirongdev.mineru-api.plist.in` into `~/Library/LaunchAgents/` and loads it. `RunAtLoad` +
  `KeepAlive` (SIGKILL → back in ~3 s), log in `~/.local/var/log/mineru-api.log` (stdout and stderr in one file).
  A LaunchAgent starts at **login, not at power-on**: this Mac auto-logs-in (`autoLoginUser`), which is what makes it
  come up after a reboot — turn auto-login off and nothing starts until someone logs in. The reboot path itself has not
  been exercised, only load, restart and kill. The agent passes `HF_HUB_OFFLINE=1` + `MINERU_MODEL_SOURCE=local` so a
  boot before the network is up cannot stall on Hugging Face, and no `HF_TOKEN`. `mineru-start` / `mineru-stop` are
  the ad-hoc path and refuse while the agent holds `:11236`; `make mineru-agent-restart` / `mineru-agent-uninstall`
  manage the agent. The other agents on this Mac are ansible-managed from the homelab repo; this one is not yet, and
  the plist says so.
- **Smoke test, not a benchmark** (M5 Max, MinerU 3.4.5, one synthetic page with a heading, mixed Chinese/English
  text and a table): the first request took 12.4 s (not broken down — presumably lazy model initialisation), later ones 1.2–1.4 s; the process holds
  about 3.4 GB resident. Heading, both languages and the table came out right. No real-document accuracy or throughput
  figures yet.

## mlx_lm.server (legacy)

The original single-model server from mlx-lm, kept on `:5001` for testing a model
straight out of mlx-lm without omlx in the way. One model at a time, no LRU
memory management, no embeddings/rerank/audio endpoints.

```bash
make server-start         # SERVER_MODULE=mlx_vlm.server for VLMs
make verify               # smoke-test + inspect the local config.json
```

## Process and log files

omlx under Homebrew logs to `$(brew --prefix)/var/log/omlx.log` and
`~/.omlx/logs/`; the repo-root `omlx-server.pid`/`.log` pair is used only by the
source-install fallback. The other servers do use repo-root PID + log
files: `vllm-server.*`, `sd-server.*`, `mlx-serve.*`, `mlx-server.*`; MinerU's ad-hoc pair is
`vendor/mineru/mineru-api.{pid,log}` (gitignored); its LaunchAgent logs to `~/.local/var/log/mineru-api.log`.

## Metrics (Prometheus)

omlx has **no `/metrics` endpoint** (re-checked on 0.8.5, 2026-12-05) and, as of 0.6.3rc2,
bundled no `prometheus_client` or OpenTelemetry — `/metrics`, `/v1/metrics`, `/api/metrics`, `/stats` and
`/v1/stats` all 404. Its counters live in two places instead:

| Source | Auth | Cadence | Has |
|--------|------|---------|-----|
| `GET /admin/api/stats`, `GET /admin/api/activity` | admin session cookie | live | tokens, requests, **memory pressure, queue depth**, all-time averages |
| `GET /api/status` | the **normal API key** (`Authorization: Bearer`), not the admin cookie | live | **`active_requests` / `waiting_requests`**, loaded models, model memory used vs ceiling, cumulative tokens, `cache_efficiency`, session-average prefill/decode tok/s |
| `~/.omlx/stats.json` | none | flushed every 300s | raw cumulative tokens/requests/durations, per model |

`/api/status` is the one to script (a statusline, or a "is the box idle?" gate before a
benchmark). Checked on the M5 Max (omlx 0.8.5) where `auth.api_key` is set; not checked with it
`null`. Its `avg_*_tps` fields are averages over the server's uptime, mixed with whatever else
was running — **not** a benchmark number. **On a shared server, poll it until
`active_requests` is 0 before timing anything**, and afterwards check the log for any request
that overlapped: a long request is logged only when it *finishes*, so a check made right after
your run can miss it.

The admin API needs a cookie from `POST /admin/api/login`, which requires
`auth.api_key` to be set in `~/.omlx/settings.json` (it is, on the M2 Pro), so
those endpoints return 401 to anything scripted without a session. Do **not** reach for
`skip_api_key_verification: true` to dodge that — omlx listens beyond loopback
(every tailnet peer on the M2 Pro; `0.0.0.0` with the Makefile default) with
`cors_origins: ["*"]`, so it would open the whole admin panel (settings
edits, cache clears) to everything that can reach the port.

### The textfile collector

`make omlx-metrics` renders `stats.json` into a Prometheus textfile-collector
snapshot. No auth, and nothing hits the inference server.

```bash
make omlx-metrics-preview    # render to stdout, write nothing
make omlx-metrics            # write $OMLX_TEXTFILE_DIR/omlx.prom
```

Default output is
`~/.local/var/lib/node_exporter/textfile_collector/omlx.prom`; override with
`OMLX_TEXTFILE_DIR`. Run it from cron/launchd every 60s.

**node_exporter must be told where to look.** The MacBook's agent runs bare
`--web.listen-address=:9100`, so the textfile collector currently reads nothing.
The plist is Ansible-managed (`homelab/macbook/ansible/playbooks/node-exporter.yaml`,
"Do not edit by hand") — add the flag there, not in `~/Library/LaunchAgents`:

```
--collector.textfile.directory=/Users/matthew/.local/var/lib/node_exporter/textfile_collector
```

Verify with `node_textfile_scrape_error 0` on `:9100/metrics`.

### Querying it

The file stores raw cumulative sums, not the pre-averaged `avg_prefill_tps` the
admin endpoint returns — that average is smeared over all time and cannot show a
trend, while `rate()` over these counters can:

```promql
# prefill tok/s. Cached tokens are served from the KV cache and never
# prefilled, so they come out of the numerator.
rate(omlx_processed_prompt_tokens_total[30m]) / rate(omlx_prefill_seconds_total[30m])

# decode tok/s, per model
rate(omlx_model_completion_tokens_total[30m]) / rate(omlx_model_generation_seconds_total[30m])

# KV cache hit ratio
rate(omlx_cached_prompt_tokens_total[30m]) / rate(omlx_prompt_tokens_total[30m])
```

Every metric is emitted twice: unlabelled (`omlx_*`, server-wide) and per model
(`omlx_model_*{model="<slug>"}`). Don't mix them in one `sum()`.

**Keep `rate()` windows ≥ 15m, 30m+ preferred.** The source file only lands
every 300s (`server_metrics._SAVE_INTERVAL`), so the counters are step-shaped
and any shorter window mostly reads zero.

### What it cannot tell you

- **Latency.** Counters and all-time averages only — no TTFT, no percentiles,
  no per-status-code errors. Those need client-side instrumentation.
- **Memory pressure.** Admin-API only. (Queue depth — active and waiting requests — and model
  memory used vs ceiling are on `GET /api/status`, above.)
- **Speculative-decoding acceptance.** `scheduler.py` computes the acceptance
  rate purely to log it; it never reaches `ServerMetrics`. Rule 3 stands — read
  it off the `vlm_mtp stats:` log line.
- **Prefill-guard rejections.** `ServerMetrics.preflight_rejections` defines
  `hard_limit` / `admission_paused` buckets, but `record_preflight_rejection()`
  has **no caller anywhere in the package** and no route exposes it. With
  `prefill_memory_guard` on and a custom ceiling, guard rejections are
  currently invisible from every source, this collector included.

Series count grows with the model catalog — `stats.json` keeps every model ever
served and they are never evicted, so retired models keep reporting
flat counters forever.

## Pointing coding assistants at omlx

Use the `__` slug, and update it whenever the default model changes.

**Codex CLI** (`~/.codex/config.toml`) — omlx serves `/v1/responses` natively:

```toml
model_provider = "omlx"
model = "mlx-community__Qwen3.6-35B-A3B-nvfp4"

[model_providers.omlx]
name = "oMLX"
base_url = "http://127.0.0.1:8000/v1"
wire_api = "responses"
```

**Qwen Code** (`~/.qwen/settings.json`):

```json
{
  "security": { "auth": { "selectedType": "openai" } },
  "model": { "name": "mlx-community__Qwen3.6-35B-A3B-nvfp4" },
  "openaiBaseUrl": "http://127.0.0.1:8000/v1"
}
```
