# Qwen3.8-27B variants on M5 Max — 2026-12-05

**Host**: Apple M5 Max, 128 GB (`scripts/detect_machine.sh` reports 460 GB/s — see the
bandwidth note below; it is a conservative table value, not a measurement).
**Server**: omlx **0.8.5**, `model_fallback: false`.
**Question**: is there a faster Qwen3.8-27B than the deployed `lmstudio-community/
Qwen3.8-27B-MLX-4bit` + `z-lab/Qwen3.8-27B-DFlash2`?
**Method**: server-reported `usage.generation_tokens_per_second` (excludes TTFT), greedy,
512 tokens, two prompts (200-word prose; an LRU-cache coding task), two discarded warm-ups
(the first pays the model load), **median of clean runs**. 6 timed runs per prompt
(8 for the two slow bare cells). Driver: ad-hoc scripts, not committed. Each speculative
mode was confirmed armed from the server log before its number was believed (hard rule 3).

**Contamination**: a LiteLLM background health check (~every 31 s, 3 requests,
`max_tokens=16` — LiteLLM's default for non-wildcard deployments) targets
`Qwen3.8-27B-MLX-4bit` itself and was left running. Any run overlapped by *any* request
that was not ours is dropped. That leaves **n = 2–5 clean runs per cell**; two cells have
n = 2 (marked LOW n).

## Headline

1. **No tested variant beats the deployed one. 4-bit + DFlash2 is fastest: 90.1 tok/s
   prose, 79.7 code** — +31% / +25% over the best MTP-based alternative (oQ4e), +41% / +33%
   over mxfp4 + the external MTP drafter.
2. **The speculation method decides the ranking, not the quantization.** Bare, the three
   checkpoints sit within ~14% of each other (31.0–35.5); with speculation they spread
   from 60 to 90.
3. **Bare, mxfp4 is the fastest checkpoint (+10–12% over 4-bit)** — consistent with it being
   the smallest (15.2 GB vs 16.1 GB) — and oQ4e the slowest, consistent with its ~5.04
   bits/weight.

## Results (tok/s, median of clean runs)

| Checkpoint (file size) | Mode | prose | code | tokens/round | accepted |
|---|---|---:|---:|---:|---:|
| lmstudio 4-bit (16.1 GB) | bare | 31.88 (n=2, LOW n) | 31.66 (n=3) | — | — |
| lmstudio 4-bit | **DFlash2** | **90.12** (n=5) | **79.65** (n=4, range 75.1–95.0) | 3.61 | 76.6% |
| mlx-community mxfp4 (15.2 GB) | bare | 35.18 (n=4) | 35.45 (n=4) | — | — |
| mxfp4 | external `MTP-mxfp4` drafter (`vlm_mtp`) | 63.77 (n=4) | 59.95 (n=4) | 2.34 | 66.8% |
| Jundot oQ4e-mtp (17.5 GB) | bare (`mtp_enabled: false`) | 31.12 (n=2, LOW n) | 31.03 (n=4) | — | — |
| oQ4e-mtp | **native MTP head** | 68.76 (n=5) | 63.55 (n=4) | 2.97 | 76.2% |

Tokens/round and accepted are from the server log for the 512-token requests in each
cell's window (warm-ups included; requests that shared a batch with a health-check have a
hyphenated finish reason and are not counted, hence n = 11 / 14 / 14).

Speedup over the same checkpoint bare: DFlash2 **2.83× / 2.52×** (prose / code);
native MTP 2.21× / 2.05×; external MTP drafter 1.81× / 1.69×. The implied verify cost
(tokens/round ÷ speedup) is about 1.3–1.45 decode-steps for all three — a rough figure, since
tokens/round mixes both prompts — so the gap between them is **acceptance** (3.61 vs 2.97
vs 2.34 tokens per round), not verify cost.

## Not established

- **Quality.** oQ4e is ~5.04 bits/weight with imatrix-weighted rounding against ~4.5 for
  plain 4-bit/mxfp4; the model card's claim of lower quantization error was **not
  evaluated here**. It costs −24% / −20% decode vs the deployed pair for that unmeasured gain.
- **Speculation is not shown to be output-preserving.** The same 300-token greedy prompt
  diverged between spec-on and bare for 4-bit (at 29% of the text) and mxfp4 (15%); both
  stayed coherent and mxfp4's final answer was correct in both modes. oQ4e matched, but
  all 300 tokens were reasoning so that check is weak. **Confounded**: health-check
  requests joining a batch change kernel shapes, which can flip a greedy argmax even
  without speculation; bare-vs-bare reproducibility was not measured.
- **Untested combinations**: DFlash2 on the mxfp4 or oQ4e checkpoint (mxfp4 is 11% faster
  bare, so it might exceed 90 — but the drafter was built against the 4-bit's target and
  pairing quality is unknown); the other DFlash2 drafters on HF; running two models
  concurrently.
- The code cell for DFlash2 is **noisy** (75–95 across clean runs); its median is a weak
  estimate.

## Bandwidth note

Bare 4-bit decode of 31.88 tok/s over ~15.2 GB of language-backbone weights (16.1 GB file
minus the ~0.9 GB vision encoder) is ≈ **485 GB/s**, above the 460 GB/s the repo's script
prints. `detect_machine.sh` documents that for chips with several GPU SKUs it lists the
**lower** bandwidth as a conservative budget, so this machine is likely the higher SKU.
Do not read "% of peak" off the 460 figure.

## Operational notes

- Downloaded as additions only, under new names — the deployed `Qwen3.8-27B-MLX-4bit` name
  is used by the LiteLLM health check and was not renamed. The deployed entry was restored
  byte-for-byte and DFlash re-confirmed armed afterwards.
- **All three candidates were deleted the same day** (`Jundot/Qwen3.8-27B-oQ4e-mtp`,
  `mlx-community/Qwen3.8-27B-mxfp4`, `mlx-community/Qwen3.8-27B-MTP-mxfp4`; ~30 GiB, plus
  their 4 KB HF-hub metadata stubs and settings entries). Not retried because DFlash2 on
  the deployed 4-bit won; re-download with `make model-download` if the untested
  combinations above (DFlash2 on mxfp4/oQ4e, an oQ4e quality evaluation) are ever pursued.
- `/v1/models/{id}/unload` returns 401 on this server (API key required); unloading was
  done by the restart that discovering the new models required anyway.
- Per `docs/serving.md`, `vlm_mtp_enabled` conflicts with `dflash_enabled` and
  `mtp_enabled`, so each checkpoint here was run with exactly one speculative path.
  Whether DFlash and a native MTP head can be enabled together was **not tested**.
