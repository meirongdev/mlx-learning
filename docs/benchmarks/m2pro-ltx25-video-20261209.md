# M2 Pro: LTX-2.5 video through ltx-2-mlx `--low-ram` — 2026-12-09

**Host**: Apple M2 Pro (19-core GPU), 32 GB, 200 GB/s, `iogpu.wired_limit_mb=27648` (`make detect-machine`), macOS 27.0.1
**Runtime**: **ltx-2-mlx 0.18.0**, commit `fb838fb` (2026-12-03, `dgrauet/ltx-2-mlx`, installed by `make ltx-install`),
mlx 0.32.2, transformers 5.3.0, ffmpeg 9.1
**Weights**: `dgrauet/ltx-2.5-mlx-q8` (69.6 GB on disk, both transformers + Gemma 4 text tower) and the detailing IC-LoRA
`Lightricks/LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler` (0.3 GB), in `models-ltx/`
**Power**: AC, 100% charged, checked before the runs.
**Other servers**: omlx 0.8.5 (0.9 GB RSS, nothing large loaded) and mlx-serve 26.12.2 (no model resident) stayed up and
idle; neither was checked for incoming requests during the runs.

The [2026-12-06 survey](./m2pro-generation-stack-20261206.md) found no video model that fits this machine: mlx-serve
refuses LTX-2.5 (it keeps ~25.6 GB resident) and Wan2.2 TI2V-5B on mlx-video projects to ~67 min per clip with a 37.5 GB
footprint. ltx-2-mlx is a different runtime for the same model family: `--low-ram` maps the 22B transformer from SSD and
streams it block by block instead of holding it resident. Its author publishes M2 Pro 32 GB numbers in
`docs/PIPELINES.md`; this report checks them on this machine.

## Headline

**LTX-2.5 runs on the M2 Pro, and faster than its author's own M2 Pro figures.** `--dfr`, q8, `--low-ram`, 768×512 at
24 fps, with audio:

| Clip | This machine | Author (PIPELINES.md) | Peak Metal | Max RSS |
|---|---:|---:|---:|---:|
| 49 frames (2.0 s) | **216.5 s** (2 runs, identical) | ≈ 277 s | **14.86 GB** | 8.7–8.9 GB |
| 137 frames (5.7 s; 145-frame canvas) | **618.0 s** | ≈ 783 s | **15.07 GB** | 9.0 GB |

That is about **107 s of compute per second of video** at both lengths, 21–22% under the author's times. The author's
figures carry no version or date, so the gap cannot be attributed. The peak sits in the VAE decode and stays inside a
budget of ~15 GB: it fits beside omlx's 10 GB cap, **not** beside a model mlx-serve holds resident (Qwen-Image-2.1 is
15.8 GB; together they would pass the 27 GB wired limit).

**`--distilled` with `LTX2_COMPUTE_DTYPE=float16` is 2.2× faster** — ~48 s per second of video (5 s in 239.9 s), same
~15 GB peak — and held up on a 2D anime prompt; see [below](#faster---distilled-with-float16-compute-anime-prompt).

## Method

`make ltx-generate`'s command, run in-process under a wrapper that reports wall time and `mx.get_peak_memory()`, inside
`/usr/bin/time -l`:

```bash
ltx-2-mlx generate --dfr --model models-ltx/dgrauet__ltx-2.5-mlx-q8 \
  --detailing-lora models-ltx/Lightricks__.../ltx-2.5-22b-ic-lora-pixel-spatial-upscaler-x2-1.0.safetensors \
  -p "a fox in the forest" -W 768 -H 512 -f 49 --frame-rate 24 --seed 42 --low-ram -o out.mp4
```

The prompt and size are the author's example. One 25-frame warm-up first (the first run after the download, cold page
cache), then 49 frames twice and 137 frames once, back to back.

## Results

| Run | Wall | Prompt encode | Stage 1 (8 forwards, half res) | Stage 2 (3 forwards, full res) | Decode + mux | Peak Metal | Peak footprint |
|---|---:|---:|---:|---:|---:|---:|---:|
| Warm-up, 25 frames | 145.0 s | 14.7 s | 5.3 s/forward | 24.5 s/forward | 4.3 s | 9.88 GB | 22.3 GB |
| 49 frames, run 1 | 216.5 s | 13.2 s | 8.3 s/forward | 41.3 s/forward | 7.7 s | 14.86 GB | 22.1 GB |
| 49 frames, run 2 | 216.5 s | 13.5 s | 8.2 s/forward | 41.2 s/forward | 7.2 s | 14.86 GB | 22.1 GB |
| 137 frames | 618.0 s | 13.0 s | 20.6 s/forward | 132.8 s/forward | 28.6 s | 15.07 GB | 22.3 GB |

Per-forward times are the CLI's own refined estimates. The author's 49-frame run: 10.7 s/forward in stage 1, 53.5 in
stage 2, 14.0 GB peak Metal, 10.8 GB max RSS. Stage 2 dominates (57% of the 49-frame run, 64% of the 137-frame one) and
grows faster than the clip: 2.8× the tokens (4,128 → 11,424) cost 3.2× per forward.

- **Swap**: 3.08 GB used before the warm-up, 4.69 GB after it, then 5.11 → 5.57 → 4.74 GB across the three timed runs;
  `memory_pressure` reported 75–77% free throughout. The two 49-frame runs took the same time to a tenth of a second, so
  the swap growth did not slow anything measurably.
- **Determinism**: the two 49-frame runs (same seed) wrote byte-identical mp4 files.
- **Output**: H.264 768×512 at 24 fps plus a 48 kHz AAC track. Samples in `artifacts/ltx/` (gitignored).

**Quality**, by eye on three frames per clip: the 49-frame clip is a photoreal fox, stable across frames. The 137-frame
clip, same terse prompt and seed, became an anthropomorphic fox in a jacket — temporally consistent, but the subject
changed with the clip length. Write detailed prompts (`ltx-2-mlx enhance` rewrites one with the Gemma text tower).

## Faster: `--distilled` with float16 compute (anime prompt)

Run later the same day, same host, runtime and pack, back to back with no warm-up of its own (the pack had just run
`--dfr`; `--distilled` loads the same `transformer-distilled.safetensors`). The prompt is a stylized one, because the
question was whether 2D animation can take the cheaper mode:

> 2D anime style animation, cel shading, clean line art, flat colors. A girl with short blue hair in a yellow
> raincoat runs along a rainy city street at dusk, neon signs reflecting in puddles, water splashing under her boots.
> The camera tracks alongside her at the same speed. Soft rain sound and footsteps.

`--distilled` is the same half-res 8-step stage 1, 2× latent upsample and 3-step stage 2, without DFR's keyframe slots
and IC-LoRA: stage 1 runs over 672 video tokens instead of 864, stage 2 over 2,688 instead of 4,128.
`LTX2_COMPUTE_DTYPE=float16` runs the DiT's attention and feed-forward in float16 (the residual stream stays float32).

| Run (768×512, 24 fps, seed 42) | Wall | Stage 1 | Stage 2 | Decode + mux | Peak Metal |
|---|---:|---:|---:|---:|---:|
| `--distilled`, 49 frames, run 1 | 148.4 s | 6.4–6.6 s/forward | 21.9 s/forward, one forward 29 s | 6.5 s | 14.56 GB |
| `--distilled`, 49 frames, run 2 | **140.2 s** | 6.4 s/forward | 21.9 s/forward | 6.4 s | 14.56 GB |
| `--distilled` + float16, 49 frames | **119.3 s** | 6.4 s/forward | 17.2 s/forward | 6.4 s | 14.56 GB |
| `--dfr`, 49 frames (reference) | 203.7 s | 8.0 s/forward | 39.2 s/forward | 6.4 s | 14.86 GB |
| `--distilled` + float16, **121 frames (5.0 s)** | **239.9 s** | 10.5 s/forward (1,536 tokens) | 40.3 s/forward (6,144) | 18.6 s | 14.77 GB |

- **Speed**: `--distilled` + float16 is 41% under `--dfr` at 49 frames, and **~48 s of compute per second of video**
  at 121 frames against `--dfr`'s ~107 — 2.2× faster. Float16 alone took 15% off, all of it in stage 2.
- **Determinism**: the two plain `--distilled` runs wrote byte-identical files; float16 changes the bytes (small
  differences in the last frames), as expected.
- **Quality**, by eye on three frames per 49-frame clip and four of the 121-frame one: all hold the cel-shaded anime
  look, the character (blue hair, yellow raincoat, boots) stays consistent across the 5 s clip, and the tracking
  shot keeps the street scrolling. `--dfr` gave a different composition (smaller figure) with slightly crisper line
  art; for flat-colour animation the difference is small. The detailed prompt kept the subject stable at 121 frames,
  unlike the terse fox prompt above.
- **Swap** kept growing across these five runs: 3.36 GB → 6.57 GB used (the swap file grew to 8 GB), with no slowdown
  between the two identical `--distilled` runs beyond the first-run 8 s.

## What it means for longer videos

At ~107 s per second of video (`--dfr`), a 5.7 s shot is ~10 min and 10 minutes of finished video is ~18 hours of
compute at 768×512, one take per shot; `--distilled` + float16 at ~48 s per second brings that to ~8 hours. A single generation tops out near 6 s on 32 GB (the README puts 193 frames at 64 GB+), and
`extend` re-encodes and re-decodes the whole clip on every step while details drift within seconds, so long videos are
cut into shots and stitched.

## Not measured

- `--one-stage` and `--two-stage` on this machine (the author lists M2 Pro times for both), and `--distilled` on
  photoreal prompts.
- `LTX2_SOL_TAU` (block-sparse stage-2 attention; the author reports 12–22% on an M1 Max) and resolutions below
  768×512.
- Smaller models. FastMetal-1.3B-QAD is the next one to compare against `--distilled`; the candidates are listed in
  [models-m2pro.md](../models-m2pro.md#video--ltx-2-mlx-cli-not-a-server).
- I2V (`--image`), longer prompts, other resolutions, and anything past 145 frames.
- Whether mlx-serve or omlx loading a model mid-run pushes this into heavy swap.
