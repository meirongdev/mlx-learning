# Qwen-Image-2.1-Turbo vs MiniMax-H3-Image on the M2 Pro (mlx-serve, 2026-12-12)

**Verdict: it depends on what matters, speed or detail.** MiniMax-H3-Image follows the prompt better and renders
Chinese more exactly. It always works on a 2048×2048 canvas, so a 2048² image costs no more than a 1024² one. But at
the 1024² size callers ask for today, it is **2.1× slower** (247 s vs 119 s per image). It also needs 1.5× the GPU
memory and 3.5× the disk. Under the one-model-per-type rule only one stays. **The user kept Qwen-Image-2.1-Turbo** for its speed and
footprint; the MiniMax pack was deleted the same day. See
[models-m2pro.md](../models-m2pro.md#tried-and-rejected--do-not-retry-blind).

## Setup

| | |
|---|---|
| Machine | M2 Pro, 32 GB, 200 GB/s, GPU wired limit 27,648 MB (`make detect-machine`), AC power |
| Server | mlx-serve 26.12.2 (mlx 0.33.0), the homelab LaunchAgent, `--gpu-ceiling-gib 19`, `max_resident_models=1`. Restarted once before the MiniMax runs: mlx-serve builds its model list at startup, so a newly pulled pack answers `503 no_model` until a restart |
| A | `ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit` (rev `394f9477`): 7B MMDiT, 8 steps from the checkpoint, 9.8 GB on disk, licence `qwen-research` |
| B | `ddalcu/MiniMax-H3-Image-MLX-Serve-4bit` (rev `92d4839a`): 33.1B dense DiT, 6 steps, no CFG, 34 GB on disk, MiniMax-H3-Image Community License (**excludes the EU, UK, Republic of Korea and USA**) |
| Requests | `/v1/images/generations`, `size: 1024x1024`, per model: one discarded warm-up, then 2 seeds of an English photo prompt (a boat on a misty lake) and 1 seed each of two Chinese text prompts (the 「清风茶舍」 / 「每日营业 早九点至晚十点」 wall, and a chalkboard menu 「今日特供」「拿铁 28元」「美式 22元」「手冲 35元」). Images in `artifacts/image-ab-20261212/` |

## Speed and memory

| | Qwen-Image-2.1-Turbo | MiniMax-H3-Image |
|---|---:|---:|
| Per image, 1024² request (4 timed, all within ±0.4 s) | **119.1 s** | 247.3 s |
| Per image, 2048² request | not run (the DiT has 4× the tokens) | **248.8 s** (same work as 1024²) |
| Where the time goes | 8 steps × 14.3 s + VAE 3.8 s | encoder load + encode 3.6 s, DiT load 4.1 s, 6 steps × 38.4 s, VAE 8.6 s |
| Warm-up (includes the load) | 123.4 s | 247.4 s |
| MLX peak (`/props` `peak_bytes`) | 9.87 GB | 15.29 GB |
| Registry "resident" | 15.81 GB | 14.72 GB |
| Disk | 9.8 GB | 34 GB |

- **MiniMax renders a 1024² request on a 2048² canvas and scales it down,** as the upstream pipeline does: its log
  says `1024x1024 generated on a 2048x2048 canvas (min_generation_area 4194304)`. mlx-serve 26.12.2 has no flag to
  lower that floor. Per output pixel it is therefore ~2× *faster* than Qwen-Image, but only for callers that want
  2048².
- **Qwen-Image's 119 s matches 12-06** (118.8 s, the same mlx-serve version), so the 19 GB ceiling and the restart
  changed nothing.
- **MiniMax streams its stages.** The 15.8 GB text encoder is released after each prompt, and the DiT is reloaded,
  so the peak is the largest stage, not the sum. It fits the 19 GB ceiling with ~3.7 GB to spare; Qwen-Image leaves
  ~9 GB.
- **Neither fits a synchronous call through the homelab gateway** (Cloudflare's 100 s timeout).

## Quality (eyeballed, not scored)

| Prompt | Qwen-Image-2.1-Turbo | MiniMax-H3-Image |
|---|---|---|
| Teahouse wall (Chinese calligraphy + a small line) | Small line exact. Big line drew **風 (traditional) for 风** | Both lines exact, simplified as asked; more natural running-script brushwork |
| Chalkboard menu (4 lines, prices) | All characters and prices exact, but in a clean **printed** typeface, not the chalk handwriting the prompt asked for | All exact, in convincing chalk handwriting |
| Boat on a misty lake, 2 seeds | Good photos with warm golden haze; mist is weak; seed 2's boat has an odd pole frame | More natural, more detail; the mist is actually there (low cloud over water) |

Both models render Chinese text. Neither is FLUX-like garbage. The differences are in how literally they follow the
prompt and in photographic detail, and MiniMax is ahead on both in this small sample. n = 4 images per model and the
seeds are not comparable across models. Treat this as a direction, not a score.

## Reproduce

```bash
make detect-machine
make mlxserve-pull MLXS_REPO=ddalcu/MiniMax-H3-Image-MLX-Serve-4bit
make mlxserve-stop && make mlxserve-start          # register the new pack
curl -s localhost:11234/v1/images/generations -H "Authorization: Bearer $(cat ~/.mlx-serve/api-key)" \
  -H 'Content-Type: application/json' \
  -d '{"model":"ddalcu/MiniMax-H3-Image-MLX-Serve-4bit","prompt":"…","size":"1024x1024","seed":1,"response_format":"b64_json"}'
```

Stage timings are in `~/.local/var/log/mlx-serve.log` (`[minimax-h3-image] step i/6 …`, `[qwen-image] stages: …`).
MLX peak memory comes from `GET /props` → `memory.peak_bytes`.
