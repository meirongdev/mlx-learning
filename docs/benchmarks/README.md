# Benchmark reports

One file per investigation, named `<machine>-<subject>-<date>.md`. **This file is
an index, not a summary** — the running summary of numbers lives in
[`../performance.md`](../performance.md), and duplicating it here is what let the
two drift apart. Add a row, keep the numbers out.

This repo ships across two dev machines, so every report records which one produced
it. Raw `.log` / `.jsonl` output is gitignored on purpose — write results up rather
than accumulating logs.

## Running one

```bash
# Always start here — confirms which machine you're on.
make detect-machine

# Make sure omlx is up.
make omlx-status   # or: make omlx-start

# Default: 512-token gen, 200-word quantum-computing prompt.
uv run mlx-bench mlx-community__Qwen3.6-35B-A3B-4bit-DWQ \
                 mlx-community__Qwen3.6-35B-A3B-nvfp4

# Or just: make bench   (uses this machine's MODEL_REPO; BENCH_MODELS/BENCH_ARGS to override)
```

`scripts/mtpbench.py` is the heavier harness: N repeats per cell with a median, a
second low-predictability code prompt, and capture of omlx's `vlm_mtp stats:` log
line — which is what separates draft quality (acceptance) from verify cost.

Then: write the conclusion up as a dated `.md` here, fold the headline number into
[`../performance.md`](../performance.md), and add the row below.

## Index

| Report | Machine | Date | Subject |
|--------|---------|------|---------|
| [`m2pro-omlx-vs-vllm-mlx-20260503.md`](./m2pro-omlx-vs-vllm-mlx-20260503.md) | M2 Pro | 2026-05-03 | omlx vs vllm-mlx 0.2.9, Qwen3.6-35B-A3B in all three quants |
| [`m5-omlx-vs-vllm-mlx-nvfp4-20260503.md`](./m5-omlx-vs-vllm-mlx-nvfp4-20260503.md) | M5 | 2026-05-03 | Same comparison on NVFP4, plus the Gemma 4 VLM crash on vllm-mlx 0.2.9 |
| [`m5-qwen3.6-27b-dense-4bit-20260630.md`](./m5-qwen3.6-27b-dense-4bit-20260630.md) | M5 | 2026-06-30 | Dense 27B re-check of the MoE thesis (omlx 0.4.4) |
| [`m2pro-qwen38-27b-mtp-20260816.md`](./m2pro-qwen38-27b-mtp-20260816.md) | M2 Pro | 2026-08-16 | MTP speculative decoding on a dense model — the blanket "MTP loses" rule revisited |
| [`m2pro-qwen38-27b-mxfp4-mtp-20260816.md`](./m2pro-qwen38-27b-mxfp4-mtp-20260816.md) | M2 Pro | 2026-08-16 | Round 2: mxfp4 target + drafter precision |
| [`m5-qwen38-27b-mxfp4-mtp-20260817.md`](./m5-qwen38-27b-mxfp4-mtp-20260817.md) | M5 | 2026-08-17 | Same config on M5 — where the per-machine break-even came from |
| [`m5-gemma4-mtp-20260817.md`](./m5-gemma4-mtp-20260817.md) | M5 | 2026-08-17 | Gemma 4 MoE + Google's own MTP assistant, general vs code |
| [`m2pro-mtplx-qwen36-35b-20260821.md`](./m2pro-mtplx-qwen36-35b-20260821.md) | M2 Pro | 2026-08-21 | MTPLX 2.9.0 native MTP heads vs omlx 0.6.3rc2 |
| [`m2pro-ornith-1.5-35b-a3b-4bit-20260821.md`](./m2pro-ornith-1.5-35b-a3b-4bit-20260821.md) | M2 Pro | 2026-08-21 | Ornith-1.5 (affine 4-bit) vs the deployed NVFP4 Qwen3.6, decode and prefill |
| [`m5-inkling2-mini-20261130.md`](./m5-inkling2-mini-20261130.md) | M5 | 2026-11-30 | Inkling 2 Mini (oQ4e-mtp, looped MoE + DSpark drafter) vs Gemma 4: decode speed, time to a finished answer, and a coding + vision quality eval at three reasoning efforts |
| [`m5-qwen4-35b-a3b-20261205.md`](./m5-qwen4-35b-a3b-20261205.md) | M5 | 2026-12-05 | Qwen4-35B-A3B 4-bit with SSD n-gram offload (omlx 0.8.5): which build fits 32 GB, decode vs Gemma 4 and Inkling 2 Mini, smoke tests; `oQ4e-mtp` with MTP on vs off (build since deleted) |
| [`m5max-qwen4-35b-a3b-bf16-20261205.md`](./m5max-qwen4-35b-a3b-bf16-20261205.md) | M5 Max | 2026-12-05 | Official Qwen4-35B-A3B bf16 (113.6 GB, PLE on SSD), MTP on vs off, install traps |
| [`m5max-qwen38-27b-variants-20261205.md`](./m5max-qwen38-27b-variants-20261205.md) | M5 Max | 2026-12-05 | Qwen3.8-27B: 4-bit + DFlash2 vs mxfp4 + MTP drafter vs oQ4e native MTP, each vs bare |
| [`m2pro-qwen4-35b-a3b-20261206.md`](./m2pro-qwen4-35b-a3b-20261206.md) | M2 Pro | 2026-12-06 | Qwen4-35B-A3B 4-bit on the M2 Pro (omlx 0.8.5): decode and uncached prefill against the M5 — the last chat benchmark before the box became generation-only |
| [`m2pro-generation-stack-20261206.md`](./m2pro-generation-stack-20261206.md) | M2 Pro | 2026-12-06 | The generation-only M2 Pro: TTS (Qwen3-TTS vs Ming), ASR (Qwen3-ASR vs FireRedASR2), image (mlx-serve vs sd.cpp, Qwen-Image vs FLUX.2-klein), music (ACE-Step), why video does not fit, and an embedding + reranker retrieval eval |
| [`m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md`](./m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md) | M5 Max | 2026-12-06 | Qwen4-35B-A3B oQ4e-mtp replacing the bf16 build under the same omlx name: loads fully resident, vs bf16; why the FP8 build was rejected; the 4-bit candidates; the swap traps (stale KV cache); and a clean follow-up with the service offline — cold prefill, MTP on/off, RAM hot cache, chunked prefill under 4 concurrent long-context streams |
| [`m2pro-omlx-vs-mlxserve-speech-20261207.md`](./m2pro-omlx-vs-mlxserve-speech-20261207.md) | M2 Pro | 2026-12-07 | Could mlx-serve replace omlx for the M2 Pro's speech and embedding models? Same weights on both: parity, speed, and the mp3 formats the homelab callers need |
| [`m2pro-ltx25-video-20261209.md`](./m2pro-ltx25-video-20261209.md) | M2 Pro | 2026-12-09 | LTX-2.5 q8 through ltx-2-mlx `--low-ram` (block streaming): the first video path that fits the M2 Pro — time, peak memory and swap against the author's own M2 Pro figures, and `--distilled` + float16 as the fast mode on a 2D anime prompt |
| [`m5max-qwen4-35b-a3b-mtp-head-20261209.md`](./m5max-qwen4-35b-a3b-mtp-head-20261209.md) | M5 Max | 2026-12-09 | Did Qwen's 2026-12-07 MTP head update speed up Qwen4-35B-A3B oQ4e-mtp? Old head vs new head vs MTP off on isolated omlx instances: decode speed, MTP tokens per cycle and acceptance, output identity — single stream only, concurrent long-context load not re-run |
| [`m2pro-image-qwen-vs-minimax-20261212.md`](./m2pro-image-qwen-vs-minimax-20261212.md) | M2 Pro | 2026-12-12 | Qwen-Image-2.1-Turbo vs MiniMax-H3-Image (4-bit, mlx-serve): time per image at 1024² and 2048², stage timings, peak memory, disk, and Chinese-text / photo quality on the same prompts |
| [`m2pro-unlimited-svg-20261212.md`](./m2pro-unlimited-svg-20261212.md) | M2 Pro | 2026-12-12 | Image → SVG with Baidu's Unlimited-SVG (8-bit MLX, mlx-vlm 0.8.1 CLI): decode speed, peak memory, diagram vs photo output quality, and why it stays out of omlx |
