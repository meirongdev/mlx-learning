# Models — M5

What is installed on the **M5 MacBook Pro** (32 GB, 153.6 GB/s), and what was tried and
rejected on it. Checked against `models/` on 2026-12-05. Naming, the per-endpoint rules and the
other machines' catalogs are in [models.md](./models.md); speed numbers are in
[performance.md](./performance.md).

## On disk (omlx, `models/`)

| Model dir | Quantization | Size | Context | Notes |
|---|---|---|---|---|
| `mlx-community__Inkling-2-Mini-oQ4e-mtp` | oQ4e (NVFP4 + affine 4/8-bit, ~4.9 bpw) | ~16.9 GB incl. 0.64 GB DSpark drafter | 1M | **M5 default (chat/VLM).** Looped MoE VLM (`inkling2_loop`, 26.4B total / 3.4B active), needs omlx ≥ 0.8.1; the drafter attaches automatically (`mtp_enabled`). A **thinking model**: ~96% of tokens are reasoning at default effort — **pass `reasoning_effort: low`**; `off` does not reliably stop it. Admission 17.16 GB — **load can fail with HTTP 507** when other apps hold RAM. [Report](./benchmarks/m5-inkling2-mini-20261130.md) |
| `mlx-community__Qwen4-35B-A3B-4bit` | affine 4-bit, gs 64 | ~32 GB disk (19.74 backbone + 11.52 n-gram + 0.89 vision) | 1M | `qwen4_moe` VLM, 56.8 B stored / ~3 B active, of which a 20.5 B **n-gram embedding table** that must stay on SSD — set `qwen4_ple_ssd_offload: true` **and** `trust_remote_code: true` in `model_settings.json` (the tokenizer ships as Python); needs omlx ≥ 0.8.5. Resident with offload 19.7 GB, admission 20.18–20.38 GB — **refused (HTTP 507) until five memory-heavy apps were quit**. No MTP head. Thinking model, default `reasoning_effort: high`. Smoke-tested only (text, image, 4.9k-token retrieval); no quality eval. [Report](./benchmarks/m5-qwen4-35b-a3b-20261205.md) |

The M5 currently has no embedding, rerank, ASR or TTS model, so those endpoints there need a download first.

**Removed from the M5 — re-download if a need appears:** `mlx-community/gemma-4-26B-A4B-it-qat-nvfp4` (QAT NVFP4, ~15 GB, Gemma 4 VLM; deleted 2026-12-05 — re-download to run a Gemma arm there).

`model.hide_helper_models` is **not set** on the M5, so a standalone drafter on disk would be
listed in `/v1/models` as a selectable chat model — see
[Helper models must be hidden](./models.md#helper-models-must-be-hidden).

### Tried and rejected — do not retry blind

| Candidate | Why not |
|---|---|
| `Qwen3.6-35B-A3B` `-4bit` / `-4bit-DWQ` | DWQ is slower on the M5 and much slower on vllm-mlx. Use `nvfp4` |
| `Qwen3.8-27B` (`mxfp4`, `nvfp4`, `4bit`, + `MTP-*` drafters) | On the M5 the `mxfp4` + `MTP-mxfp4` drafter pair wins +41–98% (best bare format; start there) but is still far below MoE speed; deleted from the M5 2026-12-04 once Inkling became its default. `-8bit`/`-mxfp8`/`-bf16` exceed the 32 GB wired limit. Report: [M5](./benchmarks/m5-qwen38-27b-mxfp4-mtp-20260817.md) |
| `Qwen3.6-27B-4bit` (dense) | ~4.4 tok/s on the M5. `nvidia/Qwen3.6-27B-NVFP4` is a CUDA ModelOpt checkpoint that no MLX runtime can load |
| `Qwen4-35B-A3B-oQ4e-mtp` — **on the 32 GB M5** | Slower than the plain 4bit even with MTP on (45.33 / 46.68 vs 50.75 tok/s), 1.5–2 GB bigger, loads intermittently, and needs `xgrammar` (the default Homebrew omlx omits it; `--with-grammar` pulls ~2 GB of torch). **Not rejected on the M5 Max**, where it loads whole and is the served build ([models-m5max.md](./models-m5max.md)) |
| Gemma 4 assistant drafter (`…-qat-assistant-nvfp4`) | On the M5 −0.6% general but +21.5% code. Only worth re-downloading for code-heavy Gemma work |
| `DeepSeek-V4-Flash` (92.8 GB), `tencent/Hy3` (88.1 GB) | Do not fit 32 GB at any quantization |
