# Qwen4-35B-A3B oQ4e-mtp: Qwen's 2026-12-07 MTP head, old vs new, on M5 Max — 2026-12-09

**Host**: Apple M5 Max, **128 GB**, 460 GB/s (`detect_machine.sh`'s table value), GPU wired limit unset.
**Server**: omlx **0.8.5** (Homebrew). Every arm ran on its **own isolated `omlx serve` instance** on
`127.0.0.1:8001`, not on the LaunchAgent; the production server on `:8000` kept running beside it with the
same model resident.
**Model**: `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`, two revisions of the same repo: **`1818a053`** (2026-12-04,
the "old" head — what was deployed on 2026-12-06) and **`b2ba2a33`** (2026-12-07, "Update MTP weights (1207)",
the "new" head — deployed 2026-12-09, see [models-m5max.md](../models-m5max.md#revisions)).
**Window**: 2026-12-09 09:30:35 – 09:34:06.

**Why this exists.** On 2026-12-07 Qwen replaced the MTP head in `Qwen/Qwen4-35B-A3B` and mlx-community
re-uploaded every `oQ*e-mtp` build. The model card says "Only the MTP head changed, so outputs stay the same
and MTP decoding is faster". That was a claim, not a measurement: this report measures it.

## Headline

- **The new head is faster: +8.3% (general) / +7.1% (code) over the old head**, both with MTP on,
  single stream, short prompt. Against MTP off the speedup grew from **+35% / +35%** to **+46% / +44%**.
- The cause is visible in the server's own log: tokens per MTP cycle rose **2.34 → 2.57 (general) and
  2.12 → 2.64 (code)**, acceptance 71.5% → 79.0% and 76.7% → 80.1%.
- **Outputs are identical**: greedy text is byte-for-byte the same in every arm (old, new, MTP off) for both
  prompts — the speedup costs nothing in output.
- **Not measured, and the reason MTP is off in production: concurrent long-context load.** The
  [2026-12-06 report](./m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md) found MTP **−26% aggregate** with four
  concurrent ~99k-context streams. That was with the old head and was not re-run, so `mtp_enabled` stays
  `false`.

## What changed in the checkpoint

Tensor-level diff of the live directory (old) against the refreshed one (new), by raw bytes:
**76 of 3260 tensors differ, all named `mtp.*`** (`mtp.layers`, `mtp.fc_hidden`, `mtp.fc_embedding`,
`mtp.hyper_connection_mixer`, the `pre_fc_norm_*`); 0 tensors added or removed. Shards 3, 4 and 7 of 7
differ, the other four are byte-identical. The backbone is untouched, and every shard of the new revision
matched its published SHA256.

## Method

Same metric as the [2026-12-06 report](./m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md): server-reported
`usage.generation_tokens_per_second` (excludes TTFT), **greedy** (`temperature: 0`), non-streaming,
`max_tokens: 512`, one discarded warm-up per prompt, 3 timed runs. Prompts are the two standard ones in
[`scripts/mtpbench.py`](../../scripts/mtpbench.py) (`general`: 200-word intro to quantum computing for a
10-year-old; `code`: `merge_intervals` with type hints, docstring and five pytest cases). The chat template's
default thinking is on, so the 512 tokens include reasoning; **all 48 benchmark requests (36 timed + 12
warm-up) ended `finish_reason: length`**.

- **Three arms, six instances**, run in the order `off, new, old, old, new, off` so that drift (thermal,
  background load) cancels instead of landing on one arm. `off` is the new weights with `mtp_enabled: false`.
- **A fresh instance, base-path and SSD cache per arm**, so no cached K/V crosses arms — the same-name-swap
  trap from the 12-06 report. The live `~/.omlx/cache` (244 GB) was not used (no arm's log mentions it).
- Each instance served exactly one model, under the name `head-old` or `head-new` (a symlink to the old or new
  directory), so a fallback could not have substituted another build. The per-model settings were a copy of the
  live entry with only `mtp_enabled` set.
  ```
  omlx serve --base-path <run>/base --model-dir <run>/models --host 127.0.0.1 --port 8001 \
             --api-key <random> --headless --paged-ssd-cache-dir <run>/cache --paged-ssd-cache-max-size 8GB
  ```
- **MTP state confirmed from each instance's own log, not assumed**: `Lightning MTP enabled for …` present in
  all four MTP arms and absent in both `off` arms; 9 `MTP[n] finish=` lines per MTP instance, none in `off`.
  Tokens/cycle and acceptance come from those lines (the one belonging to each request, not a stale one).
- Each instance first ran a throwaway 32-token request to force the model load, then per prompt one discarded
  warm-up and three timed runs.
- **Live-server overlap.** Production kept answering small requests during the window (14 logged; the ones
  inspected beforehand were 16 tokens in ~0.3 s, about every 30 s). A timed run overlapping one (±0.5 s) is
  marked `*` below and **excluded from the means**: 4 of 36. Using all 36 runs changes no conclusion
  (new over old +8.4% / +7.1%).
- Driver: ad-hoc script, not committed (like the earlier Qwen4 reports); `mtpbench.py` was not used because it
  times wall-clock POST duration, not the server-reported figure.

## Results

Mean tok/s over the clean timed runs (n in the last column's note), greedy, 512 tokens:

| Arm | general | code | vs MTP off | n (general / code) |
|---|---:|---:|---|---|
| MTP off (new weights) | **139.62** | **139.53** | — | 6 / 5 |
| MTP on, **old** head (`1818a053`) | **188.66** | **187.91** | +35.1% / +34.7% | 4 / 6 |
| MTP on, **new** head (`b2ba2a33`) | **204.38** | **201.34** | +46.4% / +44.3% | 5 / 6 |
| **new over old** | **+8.3%** | **+7.1%** | | |

Per run, tok/s — instance 1 / instance 2 (`*` = overlapped a live-server request, excluded above):

| Arm | general, inst 1 | general, inst 2 | code, inst 1 | code, inst 2 |
|---|---|---|---|---|
| off | 139.58 / 139.58 / 139.53 | 139.63 / 139.67 / 139.70 | 139.44 / 139.67 / 139.33 | 139.68 / 139.55 / 138.38\* |
| old head | 178.59\* / 188.15 / 187.92 | 179.56\* / 189.20 / 189.35 | 181.59 / 191.24 / 190.41 | 181.95 / 191.43 / 190.87 |
| new head | 204.47 / 184.79\* / 203.50 | 204.93 / 204.29 / 204.72 | 201.26 / 200.65 / 201.25 | 201.05 / 202.41 / 201.39 |

TTFT was 0.04–0.10 s in all 36 timed runs (the one slower request, 0.83 s, was a discarded `off` warm-up).

**MTP telemetry** (clean runs, from the `MTP[n] finish=` log lines):

| Head | prompt | tokens/cycle | accepted | cycle time | `c` (derived) |
|---|---|---:|---:|---:|---:|
| old | general | 2.34 | 71.5% | 12.4 ms | ~1.73 |
| new | general | 2.57 | 79.0% | 12.6 ms | ~1.76 |
| old | code | 2.12 | 76.7% | 11.3 ms | ~1.58 |
| new | code | 2.64 | 80.1% | 13.1 ms | ~1.83 |

`c` = tokens/cycle ÷ speedup, the break-even of AGENTS.md's rule 2 — *derived*, not measured directly. Cycle
time = tokens/cycle ÷ tok/s; plain decode is 7.16 / 7.17 ms per token. **The new head spends a little longer
per cycle** (+2% general, +16% code) **and buys more tokens per cycle** (+10% / +25%), which nets to the
+8% / +7% above. Why the cycle got longer on code is *seen, not explained*.

## Caveats

- **Single stream, short prompt only.** Nothing here says how the new head behaves under the 4-stream ~99k
  workload that made 12-06 turn MTP off. A faster head helps when drafts are accepted; it does not change
  what verification costs at long context.
- **Not comparable with the 12-06 numbers.** That report's MTP-on figures (166.94 / 196.03 first session,
  165.7 / 197.8 follow-up) used different prompts and the old head; its prose cell is 12% below this
  report's old-head `general` cell (188.66). Only the within-session old-vs-new comparison here is controlled.
- **The old head's `code` first timed run is slow in both instances** (181.59, 181.95) with tokens/cycle 1.87,
  while its runs 2–3 sit at 190–191 with 2.25. It repeats across instances, so it is deterministic rather than
  noise, and it is included in the old-head mean; the new head shows no such dip. *Seen, not explained.*
  (Accepted % rose to 82.7% on that run while tokens/cycle fell — tokens/cycle, not acceptance %, tracks
  speed, as in the 12-06 report.)
- **Small samples**: 4–6 clean runs per cell, two instances per arm, one machine, one session, one server
  version. The gaps are far larger than the spread within a cell (new head: 200.65–204.93 across the clean
  runs), but this is not a large-sample result.
- **Isolated instance, not the production process.** Same binary (omlx 0.8.5) and same model settings except
  `mtp_enabled`, but a different `--base-path`, so server-wide settings were defaults rather than production's.
  Two ~33 GB copies of the model were resident at once (production's and the arm's); memory was not under
  pressure (about 91 GB free before the run).
- Each cell is **one short prompt**: MTP acceptance depends on the text, so other workloads will land elsewhere.

## Open items

1. **Re-run the 4-stream ~99k-context test with the new head**, MTP on vs off — the case behind
   `mtp_enabled: false`. Until then production stays off, and the +46% / +44% above applies only to a lone
   short-prompt request.
2. **Before switching MTP on in production**: clear `~/.omlx/cache` first (blocks written during earlier MTP-on
   runs can carry MTP-layer K/V from the old head; the backbone K/V is unaffected), restart, and confirm
   `Lightning MTP enabled` in the log.
