# Inkling 2 Mini (oQ4e-mtp) vs Gemma 4 26B-A4B on M5 — 2026-11-30

**Host**: Apple M5 (base), 32 GB, 153 GB/s, `iogpu.wired_limit_mb=26000` (`make detect-machine`)
**Server**: omlx 0.8.4 (bundles mlx-vlm 0.8.1, mlx 0.32.5)
**Power**: AC Power, Low Power Mode **off**, checked at the start and end of each run (and midway through the speed re-run). The adapter is
**30 W** — too small for sustained load: the battery fell 44% → 31% over the 88-minute quality eval while
reporting "charging". Decode speed did not visibly drift (see Caveats).
**Candidate**: `mlx-community/Inkling-2-Mini-oQ4e-mtp` — Thinking Machines' `Inkling-2-Mini` (26.4B total, 3.4B
active, middle 12 of 24 layers looped 3×, 5.4B effective active per token), requantized by omlx's oQ (NVFP4 experts
in layers 0–19, affine 4-bit in 20–23, 8-bit attention/embeddings); 16.85 GB on disk including a bundled 0.64 GB
"DSpark" drafter. **Baseline**: `mlx-community/gemma-4-26B-A4B-it-qat-nvfp4` as currently configured (MTP on).

This replaces an earlier version of this report measured on battery in Low Power Mode, which read 27–40% low on
absolute speed and **misstated the size of the gap** (see "What the first run got wrong").

## Headline

1. **Decode is ~⅓ slower than Gemma**: general **26.93 vs 41.79 tok/s (−36%)**, code **34.36 vs 51.14 (−33%)**.
   It also needs **~1.9 GB more memory** (17.16 vs 15.26 GB), and under a dynamic ceiling that moved between
   16.4 and 24.6 GB the first two loads were refused with **HTTP 507** until other apps freed RAM.
2. **At default reasoning effort it is a poor deal.** It spends ~96% of its tokens thinking: a 200-word intro took
   **87 s (2364 tokens) vs Gemma's 6 s**, and under a 12,288-token budget **5 of 12 coding answers were cut off
   unfinished**. Its quality eval score was *below* Gemma's (0.58 vs 0.78 mean fraction of tests passed).
3. **With `reasoning_effort: low` it was the best arm on this eval**: coding **10/12** answers fully correct
   (mean 0.91) vs Gemma's **6/12** (0.78); vision **10/10** vs Gemma's **6/10**. Median time per answer:
   70.6 s vs 14.9 s on code, 6.8 s vs 0.6 s on vision.
4. **"Smarter" holds only when its thinking is bounded.** Same model, same weights: low effort beat default effort
   on code under the same token budget. More thinking was not more correct here.

## 1. Decode speed (AC, Low Power Mode off)

`completion_tokens / wall-clock`, non-streaming, one discarded warm-up pass per model, **3 timed repeats, median**,
max_tokens 512, server sampling defaults. Driver: `scripts/mtpbench.py`.

| Model | Prompt | Median tok/s | Runs |
|---|---|---:|---|
| Inkling oQ4e-mtp (drafter on) | general | **26.93** | 26.93, 26.32, 27.80 |
| Inkling oQ4e-mtp (drafter on) | code | **34.36** | 35.04, 34.36, 31.92 |
| Gemma 4 26B-A4B QAT + assistant | general | **41.79** | 44.14, 41.79, 40.69 |
| Gemma 4 26B-A4B QAT + assistant | code | **51.14** | 52.05, 49.43, 51.14 |

Gemma is **+9.3% / +7.8%** against its own 2026-08-17 record on omlx 0.5.7 (38.25 / 47.44), with unchanged
draft acceptance. The gap Inkling→Gemma is −35.6% general, −32.8% code.

Drafter telemetry (from `~/.omlx/logs/server.log`; `mtpbench.py` reads the Homebrew log and captured nothing):

| | general | code |
|---|---|---|
| Inkling DSpark (`block=8 depth=7 adaptive`) | 53–57% accepted, 1.5–1.7 tokens/cycle, never parked | 72–77%, 2.2–2.6 tokens/cycle |
| Gemma assistant (`block_size=4`) | 50–58%, 2.5–2.7 tokens/round | 76–80%, 3.3–3.4 tokens/round |

**No bare Inkling baseline was taken**, so this report cannot say whether the drafter helps. Its adaptive
controller behaved differently on battery (it parked itself on general text) than on AC (it did not), so the
setting is machine-state dependent. Both loaded footprints: Inkling 16.76–16.83 GB (estimate 17.16), Gemma
14.84–15.49 GB (estimate 15.26). They cannot be resident together.

## 2. Time to a finished answer (single samples, max_tokens 4096)

| | Gemma | Inkling default | Inkling `low` | Inkling `off` |
|---|---:|---:|---:|---:|
| 200-word intro | **6.1 s** (248 tok) | 87.0 s (2364 tok, 2098 reasoning) | 29.9 s (824 tok) | 70.3 s (1879 tok, 1620 reasoning) |
| `merge_intervals` + 5 tests | **23.9 s** (1183 tok) | **not finished** — hit the 4096 cap (3404 reasoning), 122.7 s | 24.3 s (908 tok) | 24.9 s (878 tok) |

`reasoning_effort: off` (mapped by omlx to the template's `none`) **did not reliably disable thinking**: it still
produced 1620 reasoning tokens on the general prompt. Do not treat it as a switch.

## 3. Quality eval: coding + vision, hidden tests

Chosen with the user's workload in mind (writing code, reading images). **6 coding tasks** with hidden unit tests run
in a `sandbox-exec` jail (no network, writes confined to a temp dir), scored as the fraction of cases passed;
**5 vision tasks** on generated images with known ground truth, scored on fixed-format answers. **2 samples per task
per arm**, server-default sampling (temperature 1.0), max_tokens 12,288 (code) / 8,192 (vision). Arms were run
sequentially, Gemma first.

| Task | Gemma | Inkling default | Inkling `low` |
|---|---|---|---|
| c1 SemVer compare + strict validation (18 cases) | 1/2 full · 0.94 | 2/2 · 1.00 | 2/2 · 1.00 |
| c2 parse omlx MTP log lines (12) | 1/2 · 0.96 | 2/2 · 1.00 | 2/2 · 1.00 |
| c3 fix a buggy rolling median (11) | 2/2 · 1.00 | 2/2 · 1.00 | 2/2 · 1.00 |
| c4 expression evaluator, no `eval` (14) | 0/2 · 0.29 | 0/2 · 0.00 *(both cut off)* | 1/2 · 0.96 |
| c5 add types, pass `mypy --strict` (11) | 1/2 · 0.50 | 0/2 · 0.00 *(both cut off)* | 1/2 · 0.50 |
| c6 TTL + LRU cache (13) | 1/2 · 0.96 | 1/2 · 0.50 *(1 cut off)* | 2/2 · 1.00 |
| **Code total (12 samples)** | **6 full · 0.775** | **7 full · 0.583** | **10 full · 0.911** |
| v1 read values off a bar chart | 2/2 | 2/2 | 2/2 |
| v2 read a table, sum a column | **0/2** (sum 8278, true 8237) | 2/2 | 2/2 |
| v3 find the off-by-one in a code screenshot | **0/2** (named line 8; it is line 11) | 2/2 | 2/2 |
| v4 read a traceback screenshot | 2/2 | 2/2 | 2/2 |
| v5 read arrow directions in a diagram | 2/2 | 2/2 | 2/2 |
| **Vision total (10 samples)** | **6 full · 0.733** | **10 full · 1.000** | **10 full · 1.000** |
| Median time / answer, code | 14.9 s | 352.9 s | 70.6 s |
| Median time / answer, vision | 0.6 s | 16.9 s | 6.8 s |
| Wall time, 22 requests | 6.5 min (18k tok) | 62.6 min (117k tok) | 17.2 min (33k tok) |

What the failures were (read from the raw answers, not inferred):

- **Gemma** missed spec details: `chain_ascending/descending` in c1, an unfixed field-order case in c2, `in` counted as
  a use in c6; ran 5.6k tokens of in-line reasoning on c4 and still passed 5/14 and 3/14; wrote the non-existent
  subscript `callable[[T], K]` in one c5 sample (import-time crash). On vision it was **perfect on pure reading**
  (v1, v4, v5) and **wrong on the two tasks needing a computation or a code judgement** (v2, v3) — identically in both
  samples, so this looks systematic, not noise.
- **Inkling `low`** failed one c5 sample by importing `SupportsRichComparison` from `typing` (it lives only in
  `_typeshed`) and missed one c4 case (`unary_chains_and_plus`).
- **Inkling default** lost its points to the token budget, not to wrong code: all 5 truncated answers
  (`finish=length`) **never began answering** — 12,286 of the 12,288 tokens were reasoning and `content` was empty.
  With a larger budget it might score higher — not tested.

## Caveats

- **Small sample.** 2 samples × 6 coding tasks, 2 × 5 vision tasks. The code gap (10/12 vs 6/12 full) is suggestive,
  not significant; c4 and c5 account for most of it, and c1/c2/c6 are close.
- **The tasks are mine and spec-heavy** (hidden edge cases), which favours a careful reasoner. On the one plain
  task (c3) all three tie. Images are synthetic. Neither tests multi-file, repo-scale or tool-use work.
- **Harness corrections made during the run**, disclosed because they touched grading: the test runner could not
  import its own harness (a path bug, caught by the self-test before any model ran); two "empty answer scores 1" loopholes (c4's no-`eval` check and c5's `mypy` on an empty module) were
  closed; a 30,000-character storage cap truncated one Gemma c4 answer, so that single sample was **re-generated**
  (a fresh draw: 5/14, replacing an unscorable one); the code extractor was changed from "longest block" to "last block
  defining the entry point". **Re-grading all 65 stored answers with the final extractor changed no score.**
  Reference solutions pass all cases and empty answers pass none (self-test).
- **Charger/throttling.** 30 W adapter, battery −13 points over the run. Per-request decode speeds on long answers
  stayed in line with §1 (Inkling 29–39 tok/s, Gemma 44–50), so I found no evidence of throttling, but Gemma's long
  rows drifted 50.1 → 44.4. Re-run on a charger that covers the load before relying on the absolute times.
- Model-card benchmarks (vs Gemma 4 *31B dense* and Qwen3.8-27B) are vendor-reported and were not reproduced.
- Inkling's `reasoning_effort` was passed per request. Whether omlx's per-model `chat_template_kwargs` can pin it as
  the default is supported by the code path (`merge_chat_template_kwargs`) but **was not tested**.

## What the first run got wrong

The earlier version of this report was taken on battery with Low Power Mode on. Beyond reading 27–40% low
(Inkling −26.5% general / −36.9% code, Gemma −39.8% / −36.7% against the AC re-run), it
reported Inkling only **21% slower than Gemma on general text**. On AC it is **36% slower**. Throttling did not hit
the two models equally, so a same-day ratio taken under throttling was not a safe proxy. The code-prompt gap was
unaffected (−33% both times).

## Verdict

For *writing code and reading images* — the stated workload — **Inkling with `reasoning_effort: low` was the
strongest configuration tested**, at the price of ~⅓ lower decode speed, ~5× the time per coding answer, ~11× per
vision answer (a few seconds in absolute terms), and 1.9 GB more memory with a load that can be refused when RAM is
tight. **Inkling at default effort is not recommended**: it exhausts a 12k budget thinking and scored below Gemma.

It is a reasonable candidate for the M5 default **if** the low effort is pinned for every client. Not yet verified:
that pin (see Caveats), the drafter's contribution (no bare baseline), and results on this repo's own tasks.

## Follow-ups

1. Bare vs drafter-on Inkling (`mtp_enabled: false` in `model_settings.json`, restart).
2. Verify a per-model default `reasoning_effort: low` via `chat_template_kwargs`.
3. Re-run §1 and §3 on a charger that covers the load; add more samples on c4/c5/c6.
4. Run both models on tasks from this repo before changing the default.

## Reproducing

§1: `scripts/mtpbench.py` as in `m5-gemma4-mtp-20260817.md`. §2–§3 used a throwaway harness (tasks, sandboxed hidden
tests, generated images, grader, self-test) that is **not committed**; it lived in the session scratchpad.
