# Performance

Everything here is measured on the machines in this repo (the M2 Pro and the M5, plus
an M5 Max since 2026-12-05), not inherited from published guidance. Where the two
disagree, the measurement wins — that has happened twice (NVFP4 on M5, speculative
decoding on MoE).

Raw reports: [`benchmarks/`](./benchmarks/). Model catalog: [models.md](./models.md).

## The governing constraint

Apple-Silicon decode is **memory-bandwidth bound**: `tok/s ≈ bandwidth / bytes_read_per_token`.
Almost every result below follows from that one equation.

| Machine        | Chip            | Bandwidth   | GPU/NPU AI throughput  |
| -------------- | --------------- | ----------- | ---------------------- |
| M2 Pro MBP     | Apple M2 Pro    | 200 GB/s    | Lower                  |
| M5 MBP 14"     | Apple M5 (base) | 153.6 GB/s  | Higher (neural accels) |
| M5 Max (128 GB) | Apple M5 Max   | 460 GB/s (`detect_machine.sh` table value, conservative) | Not characterised here |

So the older M2 Pro is **faster than the base M5** for plain decode. The M5 narrows the gap on
prompt prefill (compute-bound) and on anything touching its neural accelerators.
Same build, same omlx 0.8.5, Qwen4-35B-A3B 4bit: the M2 Pro decodes **+7.5%** faster
(54.56 vs 50.75 tok/s), the M5 prefills **~2.4×** faster (~701 vs 296 tok/s at ~4.9k
tokens, methods differ slightly). The decode lead is far smaller than the 1.30×
bandwidth ratio, and the prefill gap is why the M2 Pro stopped serving chat models on
2026-12-06 — see [Qwen4 on both machines](#qwen4-35b-a3b-on-m5-fastest-decode-measured-here-but-only-the-plain-4bit-fits).
The M5 Max is a different class: 128 GB, so models that cannot load on the other two fit whole.

### Why A3B MoE instead of a dense 27B

Only the *active* weight footprint per token matters. Measured on **M5, omlx 0.4.4,
2026-06-30** against `mlx-community/Qwen3.6-27B-4bit` as it ships (dense, 64 layers,
3:1 Gated-DeltaNet/SSM linear-attention to full attention):

| Model on M5                      | Active/token | tok/s (512) | Bandwidth ceiling | % of ceiling |
|----------------------------------|-------------:|------------:|------------------:|-------------:|
| Qwen3.6-27B-4bit (dense, hybrid) | ~13.5 GB     | **~4.4**    | ~11.4 tok/s       | ~39%         |
| Qwen3.6-35B-A3B-nvfp4 (MoE)      | ~1.5 GB      | ~40–49      | —                 | —            |

The dense 27B is ~10× slower than the MoE *on the same machine*, and it is not
swap-bound — 0.31 GB of page-ins across a full 121 s decode, so the 15 GB model
stays resident under the 26 GB wired limit. It reaches only ~39% of its bandwidth
ceiling because the linear-attention layers hit an unoptimized sequential MLX
path, on top of the dense footprint. The M2 Pro has not been re-measured on this
checkpoint. Anything under ~16 GB of *active* weights is the ceiling for this class
of machine. Report: [`m5-qwen3.6-27b-dense-4bit-20260630.md`](./benchmarks/m5-qwen3.6-27b-dense-4bit-20260630.md).

## Quantization is machine-dependent

Published MLX guidance (early 2026): DWQ-4bit > standard 4bit > NVFP4 / MXFP4.
DWQ wins on perplexity, and NVFP4/MXFP4 were designed for Blackwell-class FP4
tensor cores — on MLX they were expected to fall back to FP16 and lose the
bandwidth win entirely.

**On the M5 that does not hold.** Three runs on 2026-05-03 (omlx, Qwen3.6-35B-A3B):

| Run                     | NVFP4 tok/s | DWQ tok/s | Ratio |
|-------------------------|------------:|----------:|------:|
| Cold, 512 tokens        | 39.74       | 31.33     | 1.27× |
| Cold-ish, 1024 tokens   | 36.47       | 29.23     | 1.25× |
| Warm, 1024 tokens       | **49.14**   | 32.11     | 1.53× |

The gap widens with warm state — DWQ gains ~10% from warm-up while NVFP4 jumps
~35%, which points at accelerator/kernel state rather than file cache. Warm
NVFP4 (~49 tok/s) beat the historical M2 Pro 4-bit ceiling (45.8) despite ~25%
less bandwidth. Likely cause: M5's GPU neural accelerators (Oct 2025) and/or
omlx-specific FP4 kernels.

**On the M2 Pro all three formats tie** (omlx 0.4.x: std 4bit 45.89, DWQ 45.36,
NVFP4 45.36 — within 1%). Expected: no native FP4 hardware, and all formats read
the same ~19 GB, so the 200 GB/s bus is the ceiling regardless of format.

So: **M5 → NVFP4. M2 Pro → any of the three.**

## Speculative decoding: the break-even table

`speedup = accepted_tokens_per_round / c`, where `c` is the cost of one verify
forward expressed in decode-steps. Break-even is exactly `accepted == c`.
**Measure acceptance, never assume it** — omlx prints it on the `vlm_mtp stats`
log line ([serving.md](./serving.md#enabling-mtp-speculative-decoding)), MTPLX
prints it from `mtplx tune`.

| Machine | Model | Drafter | `c` = break-even tokens/round | Measured |
|---|---|---|---:|---|
| M2 Pro | Qwen3.8-27B (dense) | omlx `vlm_mtp`, external | **~2.04** | +12–28% general, −5…−10% code (2026-08-16) |
| M5 | Qwen3.8-27B (dense) | omlx `vlm_mtp`, external | **~1.26** | **+41–98%, every cell** (2026-08-17) |
| M5 | gemma-4-26B-A4B (MoE) | omlx `vlm_mtp`, external | **~2.70** | −0.6% general, **+21.5% code** (2026-08-17) |
| M2 Pro | gemma-4-26B-A4B (MoE) | omlx `vlm_mtp`, external | — | −12%, different harness (2026-08-01) |
| M2 Pro | Qwen3.6-35B-A3B (MoE) | MTPLX, model's own MTP heads | **~1.66** | +12.9% vs its own AR, +5.2% vs omlx (2026-08-21) |
| M5 | Qwen4-35B-A3B oQ4e (MoE) | omlx Lightning MTP, model's own head | **~1.57** | **+27% general, +37% code** (2026-12-05, omlx 0.8.5; 2.0–2.15 tokens/cycle, 67–78% accepted) |
| M5 Max | Qwen4-35B-A3B bf16 (MoE) | omlx Lightning MTP, model's own head | **~1.6–1.7** (derived, not measured directly) | **+34% general, +41% code** (2026-12-05, omlx 0.8.5; 2.07–2.55 tokens/cycle, 70–79% accepted) |
| M5 Max | Qwen4-35B-A3B oQ4e (MoE), 12-04 MTP head | omlx Lightning MTP, model's own head | **~1.5 general / ~1.6 code** (derived) | **+20% general, +45% code** at short context (2026-12-06, omlx 0.8.5; 165.7 / 197.8 vs 137.5 / 136.8 tok/s on/off; 1.75–1.95 / 2.00–2.59 tokens/cycle, 65–66% / 78–88% accepted). **No gain at ~99k context, and −26% aggregate at 4 concurrent long-context streams — so MTP is *off* in production on this machine** |
| M5 Max | Qwen4-35B-A3B oQ4e (MoE), **12-07 MTP head** | omlx Lightning MTP, model's own head | **~1.76 general / ~1.83 code** (derived) | **+46% general, +44% code** vs MTP off, single stream, short prompt (2026-12-09, omlx 0.8.5, same-session A/B; 204.4 / 201.3 vs 139.6 / 139.5 tok/s on/off; 2.57 / 2.64 tokens/cycle, 79% / 80% accepted). **+8.3% / +7.1% over the 12-04 head** in the same A/B (+35% / +35% vs off, `c` ~1.73 / ~1.58). Concurrent long-context load **not re-measured** — MTP stays off in production |

Two effects, don't conflate them: **M5's verify hardware is cheap** (neural
accelerators — `c` 1.26 vs M2 Pro's 2.04 on the same dense model), and **MoE
verify is expensive** (each extra verified position costs ~4.9× more than on a
dense model *on the same machine* — the union-of-experts weight read is real).
On M5 those roughly cancel, leaving Gemma 4 at break-even on general text and a
solid win on code, where Google's drafter hits 78% acceptance.

So: **on M5 enable it for dense models unconditionally; for Gemma 4 enable it if
your workload is code-heavy, and don't bother if it is chat-heavy.** DFlash
(−19…−29%) was only ever tested on M2 Pro and remains unretested on M5. Parallel
decoding (DiffusionGemma, −68%) stays rejected everywhere.

**Quote the *effective* `c`** — backed out of the measured speedup — not the one
implied by verify time alone. The latter omits the drafter's own forward pass and
flattered MTPLX by 12% (1.46 vs 1.66 at depth 1).

The sections below are the evidence behind each row, oldest first.

## Speculative and parallel decoding lose on these MoE models — on the M2 Pro

Measured three ways on the M2 Pro, 2026-08-01. **Do not retry these blind.**
The Gemma MTP row was re-measured on the M5 on 2026-08-17 and **does not
reproduce there** — see [below](#and-on-m5-the-moe-verdict-flips-for-code).

| Method | Model | Warm tok/s, 512 tok | vs baseline |
|---|---|------:|---|
| plain autoregressive decode | Qwen3.6-35B-A3B-nvfp4 | **57.9** | baseline |
| DFlash + 4-bit draft | Qwen3.6-35B-A3B | 46.8 | **−19%** |
| DFlash + bf16 draft | Qwen3.6-35B-A3B | 40.9 | **−29%** |
| plain autoregressive decode | gemma-4-26B-A4B-it-qat-nvfp4 | **44.3** | baseline |
| Google's own MTP assistant (`vlm_mtp`) | gemma-4-26B-A4B | 38.9 | **−12%** |
| DiffusionGemma block-parallel denoising | diffusiongemma-26B-A4B-4bit | 14.3 | **−68%** |

**Why: on a sparse MoE, any scheme that processes N token positions in one
forward pass activates the _union_ of experts across those N positions, so the
weight read grows roughly with N instead of staying at the per-token active
set.** Qwen3.6-35B-A3B reads ~3B active of 35B per token; verifying a 16-token
block reads a large fraction of the full 35B. The sparsity that makes A3B/A4B
models fast on a bandwidth-bound Mac is exactly what makes parallel decoding
expensive. "Speculation beats the bandwidth limit" is a **dense-model** rule and
inverts here.

The Gemma row used Google's own purpose-built drafter (`gemma4_assistant`, 0.27 GB,
first-class omlx support), so a mismatched drafter is not the explanation for the M2 Pro
loss. The M5 round later showed the penalty, while real, is not by itself disqualifying
— see below.

### …but on dense models it only half-holds

That closing claim was tested on an actual dense model (Qwen3.8-27B, 2026-08-16,
omlx 0.5.7) and came back **half-confirmed**. Speculation stops being
structurally doomed — MTP produced a real **+12–28% on general text**, which
never happened on any MoE — but it is not a reliable win either. On a
bandwidth-bound Mac the M=4 verify forward is expensive enough that MTP needs
roughly **≥2.0 accepted tokens/round** to break even, and code generation
delivers only 1.69–1.88, making it a **net loss (−5 to −10%) on code**.

**Revised rule: on dense models speculation can pay, but only above ~2.0
accepted tokens/round — measure acceptance from omlx's `vlm_mtp stats` log line
before trusting it.** On MoE it remains a flat no.

That ~2.0 threshold is **an M2 Pro number, not a constant** — see the next
section, which measures it at ~1.26 on the M5.

Two follow-up levers were measured and both are dead ends:

- **A higher-precision drafter does not help.** Holding the base fixed and
  swapping the 4-bit draft head for an unquantized bf16 one (241 MB → 829 MB)
  moved acceptance by at most a few percent, in the *wrong* direction on general
  text (−11.8% tok/s). Draft quality is limited by the single-layer MTP
  architecture (`mtp_num_hidden_layers: 1`, `block_size: 3`), not by storage
  precision.
- **Verify cost orders monotonically by quantization group size.** At
  indistinguishable acceptance (2.42 vs 2.41), `nvfp4` gs16 gained +28% while
  `mxfp4` gs32 gained only +11%; `affine` gs64 lost 22%. Under MTP, prefer the
  smallest-group quantization available. (Mode and group size are confounded in
  this family, so the causal attribution to group size is not established.)

Full data: [`benchmarks/m2pro-qwen38-27b-mtp-20260816.md`](./benchmarks/m2pro-qwen38-27b-mtp-20260816.md)
and [`benchmarks/m2pro-qwen38-27b-mxfp4-mtp-20260816.md`](./benchmarks/m2pro-qwen38-27b-mxfp4-mtp-20260816.md).

### …and the break-even threshold is per-machine — on M5 speculation just wins

The M2 Pro round was replicated on the M5 on 2026-08-17 with the same model,
drafter, omlx version and prompts. **MTP won every cell, including code:**

| cell | M5 bare | M5 + MTP | Δ | M2 Pro Δ (same config) |
|---|---:|---:|---:|---:|
| general 512 | 8.50 | 15.01 | **+77%** | −1% |
| general 1024 | 8.45 | 16.75 | **+98%** | +11% |
| code 512 | 8.49 | 12.09 | **+42%** | −2% |
| code 1024 | 8.50 | 11.98 | **+41%** | −4% |

Acceptance was statistically identical on both machines (2.41 tokens/round on
general/1024 either way) — draft quality is a model property, so the entire
difference is **verify cost**. Backing it out of `speedup = tokens_per_round / c`:

| Machine | Cost of one M=4 verify, in decode steps | Break-even tokens/round |
|---|---:|---:|
| M2 Pro | ~2.04 | **~2.04** |
| M5 | ~1.26 | **~1.26** |

**So: on M5, enable MTP on dense models — there was no losing workload in the
tested set. On M2 Pro, check acceptance first.** This is the same neural-accelerator
story as the NVFP4 anomaly above: a batched M=4 verify is compute-dense and
bandwidth-light, exactly the shape M5 is good at, while single-token decode is
pure bandwidth, where M5 loses.

Consequence worth internalizing: **MTP inverts the machine ranking.** Bare, M2 Pro
beats M5 by 39%; with MTP, M5 beats M2 Pro in every cell (16.75 vs 13.14 at best).
"The older M2 Pro is faster" is a plain-decode statement only.

Full data: [`benchmarks/m5-qwen38-27b-mxfp4-mtp-20260817.md`](./benchmarks/m5-qwen38-27b-mxfp4-mtp-20260817.md).

### …and on M5 the MoE verdict flips, for code

Gemma 4 + Google's own assistant, measured on M5 2026-08-17 (the machine that
actually deploys it — the −12% above was an M2 Pro run):

| cell | bare | + MTP | Δ | tokens/round |
|---|---:|---:|---:|---:|
| general 512 | 38.59 | 38.25 | −0.9% | 2.57 |
| general 1024 | 38.67 | 38.56 | −0.3% | 2.63 |
| code 512 | 39.05 | **47.44** | **+21.5%** | 3.36 |
| code 1024 | 38.87 | **47.23** | **+21.5%** | 3.34 |

Break-even is **~2.70** tokens/round here. General text sits exactly on it and is a
coin flip run-to-run (best run +7.7% at 2.88, worst −8.1% at 2.37, same implied
verify cost); code clears it at 78% acceptance and wins solidly.

**The union-of-experts penalty is confirmed and now has a number.** Comparing the
two models measured on M5 the same day, each *extra* verified position costs

| Model | M | `c` | cost per extra position |
|---|---:|---:|---:|
| Qwen3.8-27B mxfp4 (dense) | 4 | 1.26 | **0.087** |
| gemma-4-26B-A4B (MoE) | 5 | 2.70 | **0.425** |

— **~4.9× more on the MoE.** So the structural argument above was right; what it
got wrong was treating the penalty as disqualifying. A drafter good enough to
clear the higher bar still wins, and Google's clears it on code.

Note the workload inversion versus the dense model: Qwen's MTP head drafts code at
44% acceptance and general at 70%, Google's assistant is 78% on code and 54% on
general. **Which workload benefits is a property of the drafter, not of
speculation.**

Full data: [`benchmarks/m5-gemma4-mtp-20260817.md`](./benchmarks/m5-gemma4-mtp-20260817.md).

## Reference numbers

Qwen3.6-35B-A3B, warmup + 512-token generation. **None of the M2 Pro chat models below
is on disk any more**: the box became generation-only on 2026-12-06 and Qwen3.6, Ornith,
Gemma 4 and Qwen4 were deleted. The rows stay as history.

### omlx (default server)

| Machine      | Bandwidth   | Best quant | tok/s | Notes |
|--------------|-------------|------------|------:|-------|
| M2 Pro 32 GB | 200 GB/s    | NVFP4 | **59.11 warm** (omlx 0.6.3rc2) | 2026-08-21. Was 58.04 on 0.5.7 and 57.9 on 0.5.4rc1 — flat across both upgrades. On 0.4.x this box measured 45.89 / 45.36 / 45.36, all tied; **the 0.4.x → 0.5.4rc1 upgrade alone added +27%** |
| M5 32 GB     | 153.6 GB/s  | NVFP4 | **39.74 cold / 49.14 warm** | omlx 0.4.x, not re-measured on 0.5.x. DWQ: 31.33 cold / 32.11 warm |

Gemma 4 (`gemma-4-26B-A4B-it-qat-nvfp4`): **44.3 tok/s warm** on M2 Pro /
omlx 0.5.4rc1; **41.79 general / 51.14 code tok/s on M5 / omlx 0.8.4**
(AC power, Low Power Mode off, assistant drafter on, 2026-11-30).

#### Inkling 2 Mini on M5: ⅓ slower decode, but the best answer quality *at low reasoning effort*

Measured 2026-11-30 on M5 / omlx 0.8.4, AC power, Low Power Mode off —
[`m5-inkling2-mini-20261130.md`](./benchmarks/m5-inkling2-mini-20261130.md).
`mlx-community/Inkling-2-Mini-oQ4e-mtp`: looped MoE VLM, 26.4B total / 3.4B active (5.4B effective), 16.85 GB
with its bundled drafter. Decode, 512 tokens, median of 3:

| Model | General | Code | Resident |
|---|---:|---:|---:|
| Gemma 4 26B-A4B QAT + assistant | **41.79** | **51.14** | 14.8–15.5 GB |
| Inkling 2 Mini oQ4e-mtp (drafter on) | 26.93 (−36%) | 34.36 (−33%) | 16.8 GB (admission 17.16) |

Speed is not the story — it is a **thinking model**. At default effort ~96% of its tokens are reasoning (a 200-word
intro: 87 s vs Gemma's 6 s), and under a 12k budget 5 of 12 coding answers were cut off with *zero* answer text. With
`reasoning_effort: low` it was the strongest arm on a coding + vision eval (6 coding tasks with hidden tests, 5 vision
tasks, 2 samples each): code **10/12** fully correct vs Gemma **6/12**, vision **10/10** vs **6/10**, at ~5× the time
per coding answer. `reasoning_effort: off` did **not** reliably stop it thinking. Small sample, author-written
spec-heavy tasks, no bare-drafter baseline, and the load can be refused (HTTP 507) when other apps hold RAM — read the
report's caveats before acting on this.

#### Qwen4-35B-A3B on M5: fastest decode measured here, but only the plain 4bit fits

Measured 2026-12-05 on M5 / omlx 0.8.5, AC power, Low Power Mode off —
[`m5-qwen4-35b-a3b-20261205.md`](./benchmarks/m5-qwen4-35b-a3b-20261205.md). The model stores 56.8 B parameters, 20.5 B
of them an n-gram embedding table, so **no build fits 32 GB whole** and every build needs `qwen4_ple_ssd_offload`.
Decode, 512 tokens, median of 3, same harness and server for all three:

| Model | General | Code | Resident |
|---|---:|---:|---:|
| Qwen4-35B-A3B 4bit (SSD n-gram, no drafter) | **50.75** | **50.75** | 19.7 GB (admission 20.18–20.38) |
| Qwen4-35B-A3B oQ4e-mtp, MTP **on** | 45.33 (−11%) | 46.68 (−8%) | 21.2 GB (admission 21.92) |
| Qwen4-35B-A3B oQ4e-mtp, MTP **off** | 35.62 (−30%) | 34.19 (−33%) | 20.8 GB |
| Gemma 4 26B-A4B QAT, **bare** (drafter deleted 2026-12-04) | 40.68 (−20%) | 40.60 (−20%) | 14.9 GB |
| Inkling 2 Mini oQ4e-mtp (drafter on) | 26.87 (−47%) | 34.21 (−33%) | 16.8 GB |

The catch is memory, not speed: the plain 4bit was refused with HTTP 507 until OrbStack, Chrome, VS Code, Discord and
Obsidian were quit (ceiling 14.85 → 20.67 GB), and it still runs at the edge (`Prefill above max_bytes` warnings from
2048 prompt tokens up). `oQ4e-mtp` (deleted) needed a tokenizer workaround and 23 load retries. Its **MTP works**
(+27% general, +37% code, effective c ≈ 1.57) but does not make up the quantization's
cost: the plain 4bit stays faster and 1.5–2 GB smaller. Smoke tests only (text, image, a
4.9k-token retrieval) — no quality eval, and no time-to-answer figure for a model that
defaults to `reasoning_effort: high`. That verdict is for the 32 GB M5 — on the 128 GB M5 Max the
same `oQ4e-mtp` build loads whole and is the served build (next section).

#### Qwen4-35B-A3B on M5 Max: fully resident, about 2× the bf16 build's MTP-on decode

Measured 2026-12-05/06 on the M5 Max (128 GB) / omlx 0.8.5 —
[`m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md`](./benchmarks/m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md) and
[`m5max-qwen4-35b-a3b-bf16-20261205.md`](./benchmarks/m5max-qwen4-35b-a3b-bf16-20261205.md).
Server-reported decode tok/s (excludes TTFT), greedy, 512 tokens, mean of 3 after a discarded
warm-up. **The prompts differ between the two reports**, so the comparison across builds is of
magnitude only; the oQ4e-mtp MTP on/off comparison below is same-session.

| Build (M5 Max) | MTP | Prose | Code | Resident |
|---|---|---:|---:|---|
| `Qwen/Qwen4-35B-A3B` bf16 (113.6 GB) | off | 62.91 | 63.05 | 66–68 GB, n-gram table forced to SSD |
| same | on | 84.29 | 88.92 | same |
| `mlx-community/Qwen4-35B-A3B-oQ4e-mtp` (35.2 GB) | on | **166.94** | **196.03** | **33.2 GB, all resident** |

The oQ4e-mtp build is ×1.98 / ×2.20 the bf16 MTP-on figures. A later same-session MTP-off run
(137.5 / 136.8 tok/s) splits it: **MTP is worth +20% / +45% at short context** (with the 12-04 head; the 12-07 head is measured below), and the rest —
63 → ~137 tok/s bare, ×2.2 — is the 4-bit weights plus the n-gram table no longer on SSD (that
split is unmeasured). MTP was confirmed active from the server log (`Lightning MTP enabled`, per-request
`MTP[n] … accept=`). Why bf16 needed the SSD mode: resident it wants 119.3 GB against a 115.4 GB
ceiling; oQ4e-mtp needs ~34 GB, so omlx picks `resident` by itself and `qwen4_ple_ssd_offload`
is not needed here (it still is on the 32 GB M5).

The official **FP8 build (`Qwen/Qwen4-35B-A3B-FP8`, 60.2 GB) was not run**: omlx 0.8.5 expands FP8
weights to bf16 at load, so resident size and decode should match bf16 and only disk shrinks (code
reading, not a measurement). The plain `Qwen4-35B-A3B-4bit` was not run on this machine, so
`oQ4e-mtp` is shown to be fast here, not best. Smoke-level (n=3, one prompt per cell); quality and
vision were not measured.

**Clean follow-up, 2026-12-06 19:00 — service offline, private loopback instance, so no other client**
(details in the report's *Follow-up*). **Cold prefill: 4.6–4.8k tok/s at 4–16k tokens, 4.5k at 63k,
3.9k at 111k (TTFT 28 s).** A cached ~99k prefix restores in 0.34–0.36 s. Decode at ~99k context is
112–119 tok/s with MTP on and 113 off. Four concurrent agent-like streams (each ~99k cached +
~2.5k new tokens, 256 out), aggregate tok/s over three rounds:

| Config | Aggregate tok/s | Per-request decode (mean) | TTFT median / max |
|---|---|---:|---|
| MTP on (baseline) | 63.7 / 79.6 / 77.9 | 30.5 | 4.6 s / 8.2 s |
| **MTP off** | **95.9 / 98.7 / 102.9** | **42.8** | **3.8 s / 5.5 s** |
| MTP on + 16 GB RAM hot cache | 65.3 / 79.8 / 83.7 | 29.9 | 4.1 s / 6.2 s |
| MTP on + chunked prefill | 71.3 / 91.7 / 88.8 | 34.8 | 4.0 s / 5.1 s |

The real agent traffic seen on this server (per-request decode median 35.6 tok/s, ~61 tok/s
aggregate) is the same order — it is what this hardware gives at that concurrency. **MTP is off in
production** (+35% aggregate, +40% per request; cost: short-prompt single-stream decode ~137 instead
of ~166–198 tok/s). The RAM hot cache (log-confirmed enabled) changed nothing and chunked prefill's
+14% is inside the round-to-round spread; neither is adopted. Three rounds, synthetic random-word
prompts, 4-way against a real median of ~2.

**New MTP head, 2026-12-09 — same-session A/B**
([`m5max-qwen4-35b-a3b-mtp-head-20261209.md`](./benchmarks/m5max-qwen4-35b-a3b-mtp-head-20261209.md)).
Qwen replaced the MTP head on 2026-12-07 (76 `mtp.*` tensors, backbone byte-identical); the served build was
refreshed from repo revision `1818a053` to `b2ba2a33`. Same machine and omlx 0.8.5, one isolated loopback instance
per arm (fresh cache), greedy, 512 tokens, `mtpbench.py`'s two prompts, 3 timed runs × 2 instances after a discarded
warm-up, runs that overlapped a production request excluded:

| Arm | general | code | tokens/cycle | accepted |
|---|---:|---:|---|---|
| MTP off | 139.62 | 139.53 | — | — |
| old head (12-04) | 188.66 (+35%) | 187.91 (+35%) | 2.34 / 2.12 | 71.5% / 76.7% |
| **new head (12-07)** | **204.38 (+46%)** | **201.34 (+44%)** | 2.57 / 2.64 | 79.0% / 80.1% |

New over old: **+8.3% general, +7.1% code**, and the greedy output text is identical in every arm. This is a lone
short-prompt request only — **the 4-stream ~99k-context case above was not re-run with the new head**, so
`mtp_enabled` stays `false` in production and the −26% result is not superseded.

**The same build on the M2 Pro** (omlx 0.8.5, 2026-12-06, power state not recorded —
[`m2pro-qwen4-35b-a3b-20261206.md`](./benchmarks/m2pro-qwen4-35b-a3b-20261206.md)):

| Machine | Decode general | Decode code | Uncached prefill, ~4.9k tokens | Resident |
|---|---:|---:|---:|---:|
| M2 Pro (200 GB/s) | **54.56** | **53.98** | 296 tok/s (median of 3, `max_tokens: 1`) | 19.4–19.5 GB, loaded with nothing quit |
| M5 (153.6 GB/s) | 50.75 | 50.75 | **~701 tok/s** (one cold request, server timing) | 19.7 GB, five apps quit first |

`mlx-bench` at 512 tokens agrees: 54.65 tok/s. The model was deleted the same day when
the M2 Pro stopped serving chat models.

#### Ornith 1.5 beats the deployed Qwen3.6 on decode, M2 Pro

Measured 2026-08-21, omlx 0.6.3rc2, same box and session —
[`m2pro-ornith-1.5-35b-a3b-4bit-20260821.md`](./benchmarks/m2pro-ornith-1.5-35b-a3b-4bit-20260821.md).
`ornith-ai/Ornith-1.5-35B-A3B-MLX-4bit` is a `qwen3_5_moe` MoE in **affine 4-bit gs64**,
against the deployed NVFP4 Qwen3.6 at near-identical size.

| Model | Quant | Decode (512) | Prefill (~4.9k) | Resident |
|---|---|---:|---:|---:|
| Ornith-1.5-35B-A3B-MLX-4bit | affine 4-bit gs64 | **63.33** (+7.7%) | 392 (−3.4%) | 18.41–18.50 GB |
| Qwen3.6-35B-A3B-nvfp4 | NVFP4 | 58.82 | **406** | 19.21–19.36 GB |

**Decode +7.7%, prefill −3.4%** — the faster decoder is the slower prefiller. Two variables
move together (model family *and* quant format), so this is not an isolated format result;
it does not contradict "all three formats tie on M2 Pro", which was measured within one model.

⚠️ **omlx's affine-4bit prefill fast path is M5-only.** `qwen35_q4_mlp` passes every
declared gate for this checkpoint (affine, gs64, 4-bit, ≥2048 prompt tokens) and still
never armed: it is gated behind `is_nax_available()`, **False on M2 Pro**. Do not expect a
prefill win from choosing an affine 4-bit checkpoint on this box — and re-run this pair on
the M5, where the gate should open.

Neither checkpoint can speculate: both declare `mtp_num_hidden_layers: 1` and ship **no
`mtp.*` weights**. Ornith's MLX build is also **text-only** — the upstream model is a VLM,
but the conversion carries no `visual.*` weights.

**Ornith took over as the M2 Pro's omlx default on 2026-08-25** on the strength of the
decode number above, and stayed it until **2026-12-06, when both it and Qwen3.6-nvfp4
were deleted** (the box became generation-only). Serving details, including the `:fast` profile and the
accuracy it costs, are in
[serving.md](./serving.md#defaults-pinning-and-fallback-are-three-different-flags).

### Generation workloads on the M2 Pro

Measured 2026-12-06, M2 Pro, omlx 0.8.5 / mlx-serve 26.12.2 / sd.cpp `8caa3f9` / mlx-video 0.0.1, AC power
(checked after the runs) — [`m2pro-generation-stack-20261206.md`](./benchmarks/m2pro-generation-stack-20261206.md).
Diffusion is compute-bound, so these are the numbers the M2 Pro's missing neural accelerators hurt most.

| Workload | Model (runtime) | Result | Resident |
|---|---|---|---:|
| Image 1024², 4 steps | FLUX.2-klein-4B (**mlx-serve**; removed from the M2 Pro 2026-12-09) | **40.5 s** — 1.9× faster than sd.cpp | 4.3 GB |
| | FLUX.2-klein-4B (sd.cpp, Q4_0) | 76.3 s (61.4 sampling + 14.0 VAE) | ~6.1 GB |
| Image 1024², 8 steps | **Qwen-Image-2.1-Turbo** 4-bit (mlx-serve) | **118.8 s**; the only model here that renders Chinese text correctly | 15.8 GB |
| Image 1024² (drawn on a 2048² canvas), 6 steps | MiniMax-H3-Image 4-bit (mlx-serve; not kept, Qwen-Image stays) — measured 2026-12-12 against Qwen-Image's re-measured 119.1 s ([report](./benchmarks/m2pro-image-qwen-vs-minimax-20261212.md)) | **247.3 s**; a 2048² image costs the same (248.8 s). More literal Chinese text and more photographic detail | 15.3 GB MLX peak |
| Image 1024², 40 steps | Qwen-Image-2.1 base 4-bit (mlx-serve) | ~576 s projected (14.3 s/step) | 15.8 GB |
| Music, 60 s | ACE-Step 1.5 XL-Turbo 8-bit (mlx-serve) | **17.6 s** (3.4× real time) | 6.6 GB |
| TTS, 760 chars | Ming-3.0-tts 0.5B 8-bit (omlx) | 3.6× real time | 1.4 GB |
| | Qwen3-TTS 1.7B CustomVoice 8-bit (omlx) | 1.7–1.9× real time (2.4–2.6× on 188 chars) | 3.0 GB |
| ASR, 481 s mp3 | Qwen3-ASR 1.7B 8-bit (omlx) | **32.5 s** (14.8× real time), 0.6% error | 2.4 GB |
| | FireRedASR2-AED (omlx) | 155.3 s, 0.5% error, no punctuation | 4.3 GB |
| Video, 2 s 768×512 + audio | **LTX-2.5 q8 (ltx-2-mlx `--dfr --low-ram`)** — measured 2026-12-09, below | **216.5 s** | 14.9 GB peak Metal |
| Video, 5.7 s 768×512 + audio | LTX-2.5 q8 (ltx-2-mlx `--dfr --low-ram`) | **618.0 s** (~107 s per second of video) | 15.1 GB peak Metal |
| Video, 2 s 768×512 + audio, anime prompt | LTX-2.5 q8 (ltx-2-mlx **`--distilled`**, `LTX2_COMPUTE_DTYPE=float16`) | **119.3 s** (`--dfr`: 203.7 s on the same prompt) | 14.6 GB peak Metal |
| Video, 5 s 768×512 + audio, anime prompt | LTX-2.5 q8 (ltx-2-mlx `--distilled`, float16) | **239.9 s** (~48 s per second of video) | 14.8 GB peak Metal |
| Video, 5 s 832×480 | Wan2.2 TI2V-5B q8 (mlx-video) | **~67 min** projected (91.8 s/step × 40); 37.5 GB peak footprint — swaps | — |
| | LTX-2.5 4-bit (mlx-serve) | refused: needs ~25.6 GB resident, ~29.7 GB free | — |
| Image → SVG, diagram (1k tokens out) | **Unlimited-SVG 8-bit** (mlx-vlm 0.8.1 CLI) — measured 2026-12-12, below | **10.0 s** wall, 197 tok/s | 5.3 GB peak |
| Image → SVG, photo (13k tokens out) | Unlimited-SVG 8-bit (mlx-vlm 0.8.1 CLI) | **101.4 s** wall, 137 tok/s mean | 5.3 GB peak |
| Embedding index, 800-char passages | Qwen3-Embedding-4B DWQ (omlx) | 2.1 docs/s Chinese, 2.4 English | 2.1 GB |
| | Qwen3-Embedding-8B DWQ (omlx) | 1.2 / 1.3 docs/s — and no measurable quality gain | 4.0 GB |
| Rerank top 20 | Qwen3-Reranker-0.6B / bge-v2-m3 / jina-v3.5 (omlx) | 0.8–1.7 s per query | 0.3–2.1 GB |
| | Qwen3-Reranker-4B 4-bit (omlx) | 9.4–10.3 s per query; **evicted 4× under the 10 GB cap** | 2.1 GB + activations |

Removed from the M2 Pro on 2026-12-07, after these runs: the sd.cpp files, the Qwen-Image-2.1 base, FireRedASR2, the 8B
embedding and every reranker. The box now keeps one model per type, except TTS, which keeps both Qwen3-TTS and
Ming-3.0-tts (the user's call, 2026-12-12). The rows for removed models stay as measurements.

**Image → SVG runs as a CLI at ~5.3 GB peak:** measured 2026-12-12, M2 Pro, mlx-vlm 0.8.1 / mlx 0.32.5, AC power
([`m2pro-unlimited-svg-20261212.md`](./benchmarks/m2pro-unlimited-svg-20261212.md)). Unlimited-SVG is a 3.3B-total /
~0.5B-active MoE, so decode is fast: 197 tok/s at the start, slowing to a 137 tok/s mean over a 13k-token SVG. The
cost of an image is its SVG's length. A flowchart comes back near-exact in 10 s, with editable `<text>` labels. A
detailed photo takes ~100 s, and its small Chinese text comes back as made-up glyphs.

**Video fits only through ltx-2-mlx's `--low-ram` block streaming** — measured 2026-12-09, M2 Pro, ltx-2-mlx 0.18.0
(`fb838fb`), mlx 0.32.2, AC power ([`m2pro-ltx25-video-20261209.md`](./benchmarks/m2pro-ltx25-video-20261209.md)).
LTX-2.5 q8 maps the 22B transformer from SSD instead of holding it resident, so the run peaks at ~15 GB of Metal
memory: 2 s of 768×512 video with audio in 216.5 s, 5.7 s in 618 s — about **107 s of compute per second of video**,
21–22% under the tool author's own M2 Pro figures. `--distilled` with `LTX2_COMPUTE_DTYPE=float16` is **2.2×
faster — ~48 s per second of video** (5 s in 239.9 s), same peak; on a 2D anime prompt it kept the style and the
character over 5 s, with line art slightly less crisp than `--dfr`. One generation tops out near 6 s on 32 GB; longer
videos are stitched from shots (10 minutes ≈ 18 h of compute with `--dfr`, ≈ 8 h with `--distilled` + float16, one
take per shot). The ~15 GB peak fits beside omlx's 8 GB
cap but not beside a model mlx-serve holds resident. Holding a video model resident (mlx-serve's LTX pack, mlx-video's
Wan2.2) still does not fit at usable speed.

**omlx's `/v1/embeddings` gets slower with bigger batches**: Qwen3-Embedding-4B runs 423 tok/s at one input per request,
278 at four, 171 at sixteen (padding), and concurrent single-input requests are serialized (no gain at 4 workers).
Index one passage per request.

**Search: Qwen3-Embedding-4B with a query instruction, no reranker.** On 100 SciFact claims the `Instruct: …\nQuery: …`
prefix on queries adds +3.6 nDCG@10 (84.7; bootstrap CI [+0.9, +6.5]); the 8B embedding adds nothing measurable on
either set; and no reranker beats the best base — the best (Qwen3-Reranker-4B, with the task instruction) reaches
86.2 (+1.5, CI [−2.2, +5.5]) at ~9.5 s per query, and every reranker lowers Chinese DuRetrieval
(97.0 → 91.4–96.0). [§6 of the report](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank).

**mlx-serve could run the same four omlx models, but its audio is WAV-only** (2026-12-07, M2 Pro, omlx 0.8.5 vs
mlx-serve 26.12.2, same weights): identical embeddings (cosine ≥ 0.99987) and ASR transcripts, Qwen3-TTS 3.0× vs
2.3–2.4× real time, ASR 28.2 vs 30.8 s on the 8-minute clip — but it refuses mp3 uploads and mp3 output, which both
homelab speech callers use, so omlx stays. [Report](./benchmarks/m2pro-omlx-vs-mlxserve-speech-20261207.md).

### vllm-mlx 0.3.0 (alternative engine)

| Machine      | Best quant        | tok/s (512)     | tok/s (1024 warm) | Notes |
|--------------|-------------------|----------------:|------------------:|-------|
| M2 Pro 32 GB | std 4bit or NVFP4 | **58.13–57.40** | **58.83–58.65**   | DWQ only 45–46 tok/s (slow path) |
| M5 32 GB     | NVFP4             | **51.09**       | **52.25**         | DWQ not tested; +5–10% vs omlx 0.4.x |

**DWQ under vllm-mlx is significantly slower than std 4-bit / NVFP4** (~46 vs
~59 tok/s on M2 Pro) — vllm-mlx lacks optimized kernels for DWQ's per-group
dequant scheme. Under omlx all three formats are equal on M2 Pro.

vllm-mlx led omlx 0.4.x on the M2 Pro, but omlx 0.5.4rc1 decodes at 57.9 tok/s against
vllm-mlx's 58.83 — parity, so there is no throughput reason to switch. Keep omlx. The M5
vllm-mlx rows have not been re-measured on 0.5.x.

### MTPLX 2.9.0 (native MTP, alternative engine)

Measured on M2 Pro 2026-08-21 —
[`m2pro-mtplx-qwen36-35b-20260821.md`](./benchmarks/m2pro-mtplx-qwen36-35b-20260821.md).
MTPLX drafts from the target model's **own MTP heads**; omlx's `vlm_mtp` attaches an
**external** drafter. It refuses to attach an MTP sidecar to an arbitrary trunk, so its
own `Youssofal/…-MTPLX-Optimized-Speed-FP16` build (affine 4-bit gs64) is forced — the
quantization change comes with the engine.

| Config | tok/s (512, median of 3) | vs omlx 0.6.3rc2 |
|---|---:|---:|
| omlx, `Qwen3.6-35B-A3B-nvfp4` | **59.11** | baseline |
| MTPLX, `--no-mtp` | **55.06** | **−6.9%** |
| MTPLX, `--depth 1` | **62.16** | **+5.2%** |

**MTP earns +12.9% inside MTPLX, but its bare decode starts 6.9% behind omlx, so the net
is +5.2%** — not enough to move the deployment, given a second 20 GB checkpoint, the loss
of nvfp4 and of omlx's embeddings/rerank/audio endpoints and multi-model LRU, and a
run-to-run spread that widens from 0.16% to ±3.5%.

Depth 1 only: acceptance falls 87% → 44% → 25% over depths 1–3, and **D3 is a net loss**
(0.95× AR). Effective `c` ≈ **1.66** at depth 1 — cheaper than the ~2.04 omlx's external
drafter needs on a *dense* model on this same box, despite this being a MoE. That is the
predicted signature of the affine-gated fast verify kernel finally arming; see
[`m2pro-qwen38-27b-mtp-20260816.md`](./benchmarks/m2pro-qwen38-27b-mtp-20260816.md) for
why it never armed under omlx. Code workloads — the ones that inverted the sign on both
prior MTP investigations — are **untested**.

## Measuring

```bash
make detect-machine   # always first — numbers are meaningless without the host
make omlx-status      # or: make omlx-start
make bench            # this machine's MODEL_SLUG
make bench BENCH_MODELS="slug1 slug2" BENCH_ARGS="--max-tokens 1024"
```

`mlx-bench` (`src/mlx_learning/benchmark_cli.py`, registered in
`[project.scripts]`) drives an **OpenAI-compatible HTTP endpoint** — it never
loads MLX in-process, so `--omlx-url` retargets it at any compatible server
(vllm-mlx, `mlx_lm.server`, MTPLX). Per model it loads → warms → times a
fixed-length generation against `/v1/chat/completions` → unloads (`--no-unload`
keeps it resident), so memory doesn't bleed between runs. Notes on comparability:

- **Warm up properly.** After a model swap the first full pass can read 25–30%
  low, which fabricates spectacular fake speedups (a bare Gemma pass once read
  25–30% low and showed MTP at "+24–70%, every cell"). Discard it, or keep the model
  resident with `--no-unload` and take a later run — and reject any bare baseline
  whose cells disagree by more than a few percent: bare decode here is flat.

- **Prefill is included.** Wall-clock from request → response, so the published
  number includes prompt processing. With the default ~30-token prompt and 512+
  generated tokens that's <5% — but short generations amortize it badly, so a
  64-token run reads low and is not comparable to a 512-token one.
- **The GPU wired limit matters** at 32 GB. Confirm `make detect-machine` before
  benchmarking; macOS resets it on reboot.
- **Record the omlx version.** The 0.4.x → 0.5.4rc1 jump moved the M2 Pro by
  +27%, which dwarfs every quantization difference on that machine.
