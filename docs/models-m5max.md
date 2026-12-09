# Models — M5 Max

What is installed on the **M5 Max** (128 GB), and what was tried and rejected on it. Checked on
2026-12-06 for the Qwen4 model only — its other models are not catalogued here, and its omlx
reads `~/.omlx/models/`, not this repo's `models/`. Naming, the per-endpoint rules and the other
machines' catalogs are in [models.md](./models.md); speed numbers are in
[performance.md](./performance.md).

## On disk (omlx, `~/.omlx/models/`)

| Model dir | Quantization | Size | Context | Notes |
|---|---|---|---|---|
| `Qwen__Qwen4-35B-A3B` (holds `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`) | oQ4e: mixed affine 4/6/8-bit, n-gram table 4-bit gs 32 | 35.2 GB disk, 33.2 GB loaded (omlx pool accounting) | 1M | **Served as `Qwen__Qwen4-35B-A3B` since 2026-12-06**; the directory deliberately keeps the official bf16 repo's name so the external model name did not change — an exception to the [naming rule](./models.md#naming), and one with a catch: omlx's KV prefix-cache keys use the model *name*, not the weights, so a same-name swap **reuses the old build's cached K/V** (observed, see the report) unless `~/.omlx/cache` is cleared first. **Loads fully resident** (log `PLE mode … resident`), so `qwen4_ple_ssd_offload` is not set; has the native MTP head but runs with **`mtp_enabled: false`** since 2026-12-06 (MTP on: −26% aggregate with 4 concurrent long-context streams, no gain at ~99k context; +20–45% only for short-prompt single-stream decode). Needs `trust_remote_code: true` and a **local one-line patch to `tokenization_qwen4.py` line 121** (`try/except ImportError` around `from xgrammar import TokenizerInfo`; upstream is unpatched and the load fails without it) — **re-downloading the repo overwrites the patch**. Short-prompt decode 165.7 / 197.8 tok/s (prose / code) with MTP on, 137.5 / 136.8 off; cold prefill 4.6–4.8k tok/s up to 16k tokens, 3.9k at 111k (omlx 0.8.5); no quality eval. [Report](./benchmarks/m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md) |

### Tried and rejected — do not retry blind

| Candidate | Why not |
|---|---|
| `Qwen/Qwen4-35B-A3B-FP8` (60.2 GB) | No resident-memory or decode gain: omlx 0.8.5 expands block-FP8 weights to bf16 at load (`dequantize_fp8_weights`), so only disk shrinks. Chosen against on code reading, **never run** — the download was stopped at ~17 GB. Its n-gram table stays FP8 and is decoded per row, which might have let it load resident; untested |
| `Qwen/Qwen4-35B-A3B` (official bf16, 113.6 GB) | M5 Max only. 62.9 / 63.1 tok/s bare, 84.3 / 88.9 with MTP, 66–68 GB resident with the n-gram table forced to SSD (omlx 0.8.5). Replaced by `oQ4e-mtp` on 2026-12-06 and deleted. [Report](./benchmarks/m5max-qwen4-35b-a3b-bf16-20261205.md) |
