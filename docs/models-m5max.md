# Models — M5 Max

What is installed on the **M5 Max** (128 GB), and what was tried and rejected on it. Checked on
2026-12-09 for the Qwen4 model only — its other models are not catalogued here, and its omlx
reads `~/.omlx/models/`, not this repo's `models/`. Naming, the per-endpoint rules and the other
machines' catalogs are in [models.md](./models.md); speed numbers are in
[performance.md](./performance.md).

## On disk (omlx, `~/.omlx/models/`)

| Model dir | Quantization | Size | Context | Notes |
|---|---|---|---|---|
| `Qwen__Qwen4-35B-A3B` (holds `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`) | oQ4e: mixed affine 4/6/8-bit, n-gram table 4-bit gs 32 | 35.2 GB disk, 33.2 GB loaded (omlx pool accounting) | 1M | **Served as `Qwen__Qwen4-35B-A3B` since 2026-12-06**; the directory deliberately keeps the official bf16 repo's name so the external model name did not change — an exception to the [naming rule](./models.md#naming), and one with a catch: omlx's KV prefix-cache keys use the model *name*, not the weights, so a same-name swap **reuses the old build's cached K/V** (observed, see the report) unless `~/.omlx/cache` is cleared first. **Loads fully resident** (log `PLE mode … resident`), so `qwen4_ple_ssd_offload` is not set; has the native MTP head but runs with **`mtp_enabled: false`** since 2026-12-06 (MTP on: −26% aggregate with 4 concurrent long-context streams, no gain at ~99k context; +20–45% only for short-prompt single-stream decode). Needs `trust_remote_code: true` and a **local one-line patch to `tokenization_qwen4.py` line 121** (`try/except ImportError` around `from xgrammar import TokenizerInfo`; upstream is unpatched and the load fails without it) — **re-downloading the repo overwrites the patch**. Short-prompt decode 165.7 / 197.8 tok/s (prose / code) with MTP on (measured with the 12-04 MTP head — see [Revisions](#revisions)), 137.5 / 136.8 off; cold prefill 4.6–4.8k tok/s up to 16k tokens, 3.9k at 111k (omlx 0.8.5); no quality eval. [Report](./benchmarks/m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md) |

### Revisions

A snapshot's revision is the first line of any `*.metadata` file under `<dir>/.cache/huggingface/`
(the commit it was downloaded from); compare it with the repo's current `sha`.

| Date | Repo revision | What changed |
|---|---|---|
| 2026-12-06 | `1818a053` (12-04 initial upload) | Deployed, replacing the bf16 build |
| 2026-12-09 | `b2ba2a33` (12-07 "Update MTP weights (1207)") | **Refreshed.** Qwen replaced the MTP head upstream and mlx-community re-uploaded every `oQ*e-mtp` build. Tensor-level diff: **76 of 3260 tensors changed, all `mtp.*`** (shards 3, 4 and 7 of 7 differ); the backbone is bit-identical, so outputs are unchanged. The model card's "MTP decoding is faster" holds: **+8.3% (general) / +7.1% (code)** over the old head, single stream, short prompt — [report](./benchmarks/m5max-qwen4-35b-a3b-mtp-head-20261209.md) |

How the refresh was done, and what to repeat next time:

- **Stage outside `~/.omlx/models`** (omlx scans every subdirectory there at startup): `cp -c -R` the live
  directory (APFS clone, instant, no extra disk) to `~/.omlx/swap-<date>/new`, run
  `snapshot_download(repo, revision=<sha>, local_dir=…)` into it — incremental, because the clone carries the
  `.cache` metadata; 139 s — then check every shard's SHA256 against the remote, `mv` live → `old` and
  `new` → live, and `make omlx-restart`.
- **The download overwrote the tokenizer patch**, as warned in the row above. Save a copy of the patched
  `tokenization_qwen4.py` before any re-download and restore it afterwards; the diff against upstream must
  be exactly the one `try/except` at line 121.
- **`~/.omlx/cache` was not cleared**, deliberately. It is 244 GB, hash-sharded and not separable per model
  (it also holds the Qwen3.8 blocks), and with the backbone unchanged and `mtp_enabled: false` the cached
  main-model K/V stays valid. **Clear it before re-enabling MTP** — blocks written during the earlier MTP-on
  runs may carry MTP-layer K/V from the old head.
- **The MTP-on numbers in the row above and in the 12-06 report were measured with the 12-04 head.** The
  [2026-12-09 A/B](./benchmarks/m5max-qwen4-35b-a3b-mtp-head-20261209.md) measured the new one on isolated
  instances: single-stream short-prompt decode 204.4 / 201.3 tok/s (general / code) with MTP on against
  139.6 / 139.5 off, **+8.3% / +7.1% over the old head**, outputs identical. **Not re-measured: the 4 concurrent
  long-context streams (−26% aggregate with the old head) that made `mtp_enabled` `false`** — so it stays
  `false` in production, and the 2026-12-09 smoke test on the live server (`17*23` → 391,
  `PLE mode … resident`, 32.69 GB loaded) exercised the MTP-off path only. Re-run the 4-stream test with the
  new head before reconsidering the switch.
- **Rollback:** `~/.omlx/swap-20261209/old` still holds the 12-06 directory, patched tokenizer included.
  It shares unchanged shards with the live copy on disk. Delete it once the refresh has proven out.

### Default reasoning effort — `xhigh` since 2026-12-09

Qwen4 takes `reasoning_effort` ∈ `xhigh` / `high` / `low` / `off`; with nothing set its own default is `high`
(`THINKING_MAPPING` in the model's `encoding_qwen4.py`). `~/.omlx/model_settings.json` now has, for
`Qwen__Qwen4-35B-A3B`, `"chat_template_kwargs": {"reasoning_effort": "xhigh"}`, so a request that names no
effort gets `xhigh`. Read at startup: needs `make omlx-restart`. Rollback: delete that key, or restore
`~/.omlx/model_settings.json.bak-20261209`.

- **It is a default, not a lock.** A request's `reasoning_effort` (or `chat_template_kwargs.reasoning_effort`)
  overrides it; `forced_ct_kwargs` is not set. Checked on the live server by prompt size — the template prepends
  `Reasoning effort is set to <level>.`, and a one-line prompt renders as **26 tokens with no effort and with
  `xhigh`, 25 with `high` or `low`**. Asking the model to quote that sentence does not work (it reports none, even
  at an explicit `xhigh`), so use the token count.
- **Turning thinking off still works.** `enable_thinking: false`, `reasoning_effort: off` / `none` and
  `thinking_budget: 0` each answered `17*23` in 3–4 tokens. The encoder rejects `enable_thinking=false` together
  with `xhigh`; omlx 0.8.5 then **retries without the effort and logs it at debug level only**, so no error and
  no trace in the normal log.
- **The cost is not measured.** Reasoning tokens count as completion tokens, so a higher effort lengthens
  time-to-answer (on Inkling the default effort was a poor deal, see [models-m5.md](./models-m5.md)). On one easy
  counting problem (n = 4 each, temperature 1.0) median completion tokens were 287 (no effort set), 250 (`high`),
  270 (`xhigh`), 153 (`low`), with `high` and `xhigh` overlapping (203–272 vs 217–335) — no measurable
  difference, and nothing here says whether `xhigh` answers hard tasks better. No quality eval.

### Document parsing — MinerU 3.4.5 (not served by omlx)

Installed 2026-12-13 for the homelab's OpenMAIC; it is a separate service (`mineru-api`, `:11236`), so its
weights are in the Hugging Face cache, not `~/.omlx/models/`. How to run it, and its traps (no auth, `six`,
concurrency 1): [serving.md](./serving.md#mineru-pdf--markdown-for-openmaic-11236).

| Weights | Size | Used by |
|---|---|---|
| `opendatalab/PDF-Extract-Kit-1.0` (rev `ed6b654c`) | 2.5 GB | pipeline half of the `hybrid-engine` backend (layout, OCR, formula, table) |
| `opendatalab/MinerU2.5-Pro-2605-1.2B` (rev `08aaea84`) | 2.2 GB | VLM half, run on MLX (`mlx 0.31.1`, `mlx-vlm 0.3.9`) |

### Tried and rejected — do not retry blind

| Candidate | Why not |
|---|---|
| `Qwen/Qwen4-35B-A3B-FP8` (60.2 GB) | No resident-memory or decode gain: omlx 0.8.5 expands block-FP8 weights to bf16 at load (`dequantize_fp8_weights`), so only disk shrinks. Chosen against on code reading, **never run** — the download was stopped at ~17 GB. Its n-gram table stays FP8 and is decoded per row, which might have let it load resident; untested |
| `Qwen/Qwen4-35B-A3B` (official bf16, 113.6 GB) | M5 Max only. 62.9 / 63.1 tok/s bare, 84.3 / 88.9 with MTP, 66–68 GB resident with the n-gram table forced to SSD (omlx 0.8.5). Replaced by `oQ4e-mtp` on 2026-12-06 and deleted. [Report](./benchmarks/m5max-qwen4-35b-a3b-bf16-20261205.md) |
