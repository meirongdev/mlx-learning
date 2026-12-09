# Models

What is on disk, the per-endpoint rules that aren't obvious from the omlx API, and
a one-line-each list of models already tried and rejected. Operational setup is in
[serving.md](./serving.md); speed numbers are in [performance.md](./performance.md).

## Naming

Model directories are `models/<HF repo with / replaced by __>`, and that same
slug is the `model` field in API requests:

```
mlx-community/Qwen3-ASR-1.7B-8bit  →  models/mlx-community__Qwen3-ASR-1.7B-8bit
                                   →  {"model": "mlx-community__Qwen3-ASR-1.7B-8bit"}
```

Preserve this so multiple models coexist under `models/`. omlx auto-discovers
every subdirectory at startup — drop a model in and `make omlx-restart`
(it does **not** rescan live).

## Catalog

On disk per machine. **M5** was checked against `models/` on 2026-12-05; the **M2 Pro**
on 2026-12-07. The M2 Pro holds **no chat model** since 2026-12-06 (generation-only — see
[AGENTS.md](../AGENTS.md#the-machines)); its image and music models are not under
`models/` either, see [Generation models](#generation-models--m2-pro). The **M5 Max**
(128 GB) was checked on 2026-12-06 for the Qwen4 model only — its other models are not
catalogued here, and its omlx reads `~/.omlx/models/`, not this repo's `models/`.
Speed numbers live in
[performance.md](./performance.md), not here.

| Model dir | Quantization | Size | Context | On disk | Notes |
|---|---|---|---|---|---|
| `mlx-community__Inkling-2-Mini-oQ4e-mtp` | oQ4e (NVFP4 + affine 4/8-bit, ~4.9 bpw) | ~16.9 GB incl. 0.64 GB DSpark drafter | 1M | **M5** | **M5 default (chat/VLM).** Looped MoE VLM (`inkling2_loop`, 26.4B total / 3.4B active), needs omlx ≥ 0.8.1; the drafter attaches automatically (`mtp_enabled`). A **thinking model**: ~96% of tokens are reasoning at default effort — **pass `reasoning_effort: low`**; `off` does not reliably stop it. Admission 17.16 GB — **load can fail with HTTP 507** when other apps hold RAM. [Report](./benchmarks/m5-inkling2-mini-20261130.md) |
| `mlx-community__Qwen4-35B-A3B-4bit` | affine 4-bit, gs 64 | ~32 GB disk (19.74 backbone + 11.52 n-gram + 0.89 vision) | 1M | **M5** | `qwen4_moe` VLM, 56.8 B stored / ~3 B active, of which a 20.5 B **n-gram embedding table** that must stay on SSD — set `qwen4_ple_ssd_offload: true` **and** `trust_remote_code: true` in `model_settings.json` (the tokenizer ships as Python); needs omlx ≥ 0.8.5. Resident with offload 19.7 GB, admission 20.18–20.38 GB — **refused (HTTP 507) until five memory-heavy apps were quit**. No MTP head. Thinking model, default `reasoning_effort: high`. Smoke-tested only (text, image, 4.9k-token retrieval); no quality eval. [Report](./benchmarks/m5-qwen4-35b-a3b-20261205.md) |
| `Qwen__Qwen4-35B-A3B` (holds `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`) | oQ4e: mixed affine 4/6/8-bit, n-gram table 4-bit gs 32 | 35.2 GB disk, 33.2 GB loaded (omlx pool accounting) | 1M | **M5 Max** | **Served as `Qwen__Qwen4-35B-A3B` since 2026-12-06**; the directory deliberately keeps the official bf16 repo's name so the external model name did not change — an exception to the naming rule above, and one with a catch: omlx's KV prefix-cache keys use the model *name*, not the weights, so a same-name swap **reuses the old build's cached K/V** (observed, see the report) unless `~/.omlx/cache` is cleared first. **Loads fully resident** (log `PLE mode … resident`), so `qwen4_ple_ssd_offload` is not set; has the native MTP head but runs with **`mtp_enabled: false`** since 2026-12-06 (MTP on: −26% aggregate with 4 concurrent long-context streams, no gain at ~99k context; +20–45% only for short-prompt single-stream decode). Needs `trust_remote_code: true` and a **local one-line patch to `tokenization_qwen4.py` line 121** (`try/except ImportError` around `from xgrammar import TokenizerInfo`; upstream is unpatched and the load fails without it) — **re-downloading the repo overwrites the patch**. Short-prompt decode 165.7 / 197.8 tok/s (prose / code) with MTP on, 137.5 / 136.8 off; cold prefill 4.6–4.8k tok/s up to 16k tokens, 3.9k at 111k (omlx 0.8.5); no quality eval. [Report](./benchmarks/m5max-qwen4-35b-a3b-oq4e-mtp-20261206.md) |
| `mlx-community__Qwen3-Embedding-4B-4bit-DWQ` | DWQ-4bit | ~2.1 GB | — | M2 Pro | **Embedding** (2560-dim), the text default. Send queries with the `Instruct: …\nQuery: …` prefix (+3.6 nDCG@10 on English, *measured here*). [Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank) |
| `mlx-community__Qwen3-ASR-1.7B-8bit` | 8bit | ~1.9 GB | — | M2 Pro | **ASR** (`/v1/audio/transcriptions`); better multilingual/Chinese than `parakeet-tdt-0.6b-v3` |
| `mlx-community__Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` | 8bit | ~2.9 GB | — | M2 Pro | **TTS** (`/v1/audio/speech`) — see the voice list below |
| `mlx-community__Ming-3.0-tts-0.5B-8bit` | 8bit | ~1.5 GB | — | M2 Pro | **TTS**, second voice set (36 Chinese-named voices), 1.4–2.1× faster than Qwen3-TTS. Added 2026-12-06 |

**Removed from the M2 Pro 2026-12-07 — unused, not rejected; re-download if a need appears:** `Qwen3-VL-Embedding-2B-8bit` and `Qwen3-VL-Reranker-2B-8bit` (image/document retrieval, never tested here), `FireRedASR2-AED-mlx` (dialect ASR, see below), the Qwen-Image-2.1 base and the stable-diffusion.cpp files (see [Generation models](#generation-models--m2-pro)). The M2 Pro has **no `/v1/rerank` model** at all.

The M5 currently has no embedding, rerank, ASR or TTS model, so those endpoints
there need a download first.

### Tried and rejected — do not retry blind

| Candidate | Why not |
|---|---|
| `Qwen3.6-35B-A3B` `-4bit` / `-4bit-DWQ` | No gain on the M2 Pro (all three formats tie); DWQ is slower on the M5 and much slower on vllm-mlx. Use `nvfp4` |
| Non-QAT `gemma-4-26b-a4b-it-nvfp4` | Superseded by the QAT build |
| `Qwen3.8-27B` (`mxfp4`, `nvfp4`, `4bit`, + `MTP-*` drafters) | Dense, so 4–5× slower than the MoE on the M2 Pro. On the M5 the `mxfp4` + `MTP-mxfp4` drafter pair wins +41–98% (best bare format; start there) but is still far below MoE speed; deleted from the M5 2026-12-04 once Inkling became its default. `-8bit`/`-mxfp8`/`-bf16` exceed the 32 GB wired limit. Reports: [M2 Pro](./benchmarks/m2pro-qwen38-27b-mxfp4-mtp-20260816.md), [M5](./benchmarks/m5-qwen38-27b-mxfp4-mtp-20260817.md) |
| `Qwen3.6-27B-4bit` (dense) | ~4.4 tok/s on the M5. `nvidia/Qwen3.6-27B-NVFP4` is a CUDA ModelOpt checkpoint that no MLX runtime can load |
| `Qwen4-35B-A3B-oQ4e-mtp` — **on the 32 GB M5** | Slower than the plain 4bit even with MTP on (45.33 / 46.68 vs 50.75 tok/s), 1.5–2 GB bigger, loads intermittently, and needs `xgrammar` (the default Homebrew omlx omits it; `--with-grammar` pulls ~2 GB of torch). **Not rejected on the M5 Max**, where it loads whole and is the served build (row above) |
| `Qwen/Qwen4-35B-A3B-FP8` (60.2 GB) | No resident-memory or decode gain: omlx 0.8.5 expands block-FP8 weights to bf16 at load (`dequantize_fp8_weights`), so only disk shrinks. Chosen against on code reading, **never run** — the download was stopped at ~17 GB. Its n-gram table stays FP8 and is decoded per row, which might have let it load resident; untested |
| `Qwen/Qwen4-35B-A3B` (official bf16, 113.6 GB) | M5 Max only. 62.9 / 63.1 tok/s bare, 84.3 / 88.9 with MTP, 66–68 GB resident with the n-gram table forced to SSD (omlx 0.8.5). Replaced by `oQ4e-mtp` on 2026-12-06 and deleted. [Report](./benchmarks/m5max-qwen4-35b-a3b-bf16-20261205.md) |
| `Qwen3.6-35B-A3B-OptiQ-4bit` | +1.7 GB of core weights, and its speedup rides on an `optiq/mtp.safetensors` sidecar omlx cannot load. No mlx-community Qwen3.6-35B-A3B quant ships MTP tensors |
| DFlash drafter (`z-lab/Qwen3.6-35B-A3B-DFlash`) | −19…−29% on the M2 Pro; never tested on the M5 |
| Gemma 4 assistant drafter (`…-qat-assistant-nvfp4`) | −12% on the M2 Pro; on the M5 −0.6% general but +21.5% code. Only worth re-downloading for code-heavy Gemma work |
| `diffusiongemma-26B-A4B-it-4bit` | **A separate model, not a newer Gemma 4**: 14.3 vs 44.3 tok/s (−68%). omlx does not expose its diffusion tunables. Delete it if downloaded — a client can pick it from `/v1/models` and get 3× slower replies |
| `Mega-ASR-8bit`, `GLM-ASR-Nano-2512-8bit` | Both fail at the real caller's shape (10-minute mp3 chunks): Mega-ASR repeats from ~420 s (WER 470%), GLM-ASR truncates after ~45 s of audio (WER 92%); Qwen3-ASR holds 4.2% |
| `Qwen3-TTS-…-VoiceDesign-8bit`, `chatterbox-multilingual-v3` | No caller here can drive them: `podcast_creator` sends only `text` / `voice` / `output_file`. VoiceDesign needs `instructions` (its 500 error names the wrong field, `instruct`); chatterbox needs base64 `ref_audio` and has no built-in voices. `/v1/audio/voices` returning `{"voices": []}` is the cheapest tell for an undrivable TTS |
| `nemotron-3.5-asr-streaming`, `Irodori-TTS` (Japanese-only), `VoxCPM2`, `IndexTTS-2`, `MiMo-V2.5-ASR` | omlx cannot load or classify them (unknown or missing `model_type`) |
| `jinaai/jina-reranker-v3.5-mlx` (listwise), `BAAI/bge-reranker-v2-m3`, `vserifsaglam/Qwen3-Reranker-4B-4bit-MLX`, `mlx-community/Qwen3-Reranker-0.6B-4bit` | Measured 2026-12-06 behind the 4B embedding: **none beat no reranker** (the 0.6B was worst: Chinese −5.6 nDCG@10). Chinese DuRetrieval fell 1.0–1.9 nDCG@10 with each; on English only the 4B helped (+1.5, inside the noise) at ~9.5 s per query, and it was evicted four times under omlx's 10 GB cap. (jina's CC-BY-NC license is fine here — personal use; that was not the reason.) [Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank) |
| `Qwen3-Embedding-8B-4bit-DWQ` | No measurable gain over the 4B on either eval set (every bootstrap interval across zero), 1.8× slower to index, 4096-dim vectors. Removed 2026-12-07. [Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank) |
| `DeepSeek-V4-Flash` (92.8 GB), `tencent/Hy3` (88.1 GB) | Do not fit 32 GB at any quantization |
| `ddalcu/LTX-2.5-MLX-Serve-4bit` (video) | mlx-serve refuses it on the M2 Pro: ~25.6 GB resident (staged), ~29.7 GB free needed, 24.9 GB available with omlx stopped. Same RAM on the M5 |
| `Anes1032/Wan2.2-TI2V-5B-mlx-q8` (video, mlx-video) | Runs, but 91.8 s per denoise step at 832×480×121 → ~67 min per 5 s clip at 40 steps, and a 37.5 GB peak footprint that swaps. `lBroth/FastWan2.2-TI2V-5B-MLX` (DMD, 3 steps) is the untested way out; it needs an mlx-video fork. `FastVideo/FastMetal-5B-QAD` is now the maintained form of it ([Video](#video--ltx-2-mlx-cli-not-a-server)) |
| `OsaurusAI/Qwen-Image-2.1-Turbo-mflux-4bit` | mflux weight naming; mlx-serve fails with `MISSING WEIGHT: modulation.0.weight`. Use `ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit` |
| `ddalcu/Ming-Image-0.2-Design-MLX-Serve-8bit` | 28.8 GB — above the 27 GB GPU wired limit before anything else is loaded |

Before downloading anything new, read omlx's own architecture support
(`omlx.model_discovery`) instead of assuming — several well-rated candidates fail it.

## Small models — embeddings, rerank, ASR, TTS

**The constraint that applies to all of them:** on the M2 Pro omlx shares the 27 GB GPU
wired limit with the generation servers, so it is capped at **10 GB**
(`memory_guard_tier: custom`, `memory_guard_custom_ceiling_gb: 10.0` in `settings.json`,
since 2026-12-06; mlx-serve gets the other 17) and the rest is left for one image or music model at a time. **Every small model on the M2 Pro carries `ttl_seconds: 900`** — in `~/.omlx/model_settings.json`, **not** in `settings.json` (an earlier note claiming the TTLs were not in force had checked the wrong file; corrected 2026-08-25). Add one whenever you add a small model, and treat "which model" as also meaning "how often will it be paged back in".
Scores are the vendors' own unless marked *measured here*.

### Embedding — `/v1/embeddings`

| | `Qwen3-Embedding-4B-DWQ` *(default)* | `Qwen3-Embedding-8B-DWQ` *(removed)* | `Qwen3-VL-Embedding-2B` *(removed)* |
|---|---|---|---|
| Disk / dim | 2.1 GB / 2560 | 4.0 GB / 4096 | 2.5 GB / 2048 |
| Text (MMTEB) | 69.45 | **70.58** | 63.87 |
| Multimodal (MMEB-v2) | — | — | **73.2** |
| en↔zh cosine *(measured here)* | 0.68 | 0.759 | 0.789 |
| DuRetrieval / SciFact nDCG@10, query instruction *(measured here)* | 96.9 / **84.7** | 97.2 / 84.2 | — |
| Index speed, 800-char passages *(measured here)* | 2.1–2.4 docs/s | 1.2–1.3 docs/s | — |

**Pick:** the 4B, with an instruction on the **queries** (never on documents):
`Instruct: Given a web search query, retrieve relevant passages that answer the query\nQuery: <q>`, or a task-specific
instruction. It is worth +3.6 nDCG@10 on English claims (95% CI [+0.9, +6.5]) and neutral on Chinese web search. The
8B's MMTEB edge did not show up on either set (every interval across zero) — it is not worth the slower index and
bigger vectors. VL-2B is for image/document retrieval only — if it comes back, **do not repoint text search at it.**
[Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank)

### Reranker — `/v1/rerank`

**No reranker on the M2 Pro** (the last two were removed 2026-12-07). Behind the 4B embedding, all four tested
rerankers lowered Chinese DuRetrieval nDCG@10 (97.0 → 91.4–96.0), and on English none was measurably better than the
query instruction alone; the best, Qwen3-Reranker-4B, costs ~9.5 s per 20-passage query on the M2 Pro and does not fit
omlx's 10 GB cap comfortably. [Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank)

If one is ever needed: omlx 0.8.5 builds Qwen3-Reranker's own `<Instruct>/<Query>/<Document>` prompt, scores the
yes/no logits, and takes an `instruction` field (default: the web-search instruction above). Re-test on *your* corpus
before putting any reranker in a pipeline. `Qwen3-VL-Reranker-2B` (MMEB-v2 Retrieval 75.1, ViDoRe v3 60.8) is the
image-document option; it was never tested here.

### ASR — `/v1/audio/transcriptions`

`Qwen3-ASR-1.7B` is the default and the only ASR model on the M2 Pro. `FireRedASR2-AED-mlx` (4.3 GB) tied it on an
8-minute mixed zh/en mp3 (0.5% vs 0.6% error) but took **4.8× longer** (155 s vs 32.5 s) and returns **no
punctuation**; it was removed 2026-12-07. Re-download it only for dialect audio, which that test did not contain.
[Report](./benchmarks/m2pro-generation-stack-20261206.md#2-asr-omlx-v1audiotranscriptions)
`Qwen3-ASR-1.7B` degrades gracefully on noisy audio and holds up on 10-minute
chunks (4.2% WER, ~11× realtime on the M2 Pro). It has **no timestamps and no
streaming** — `REALTIME_STT_MODEL_TYPES = {"whisper", "voxtral_realtime"}` excludes
`qwen3_asr`, so real-time transcription needs a whisper-family model
(`mlx-community/belle-whisper-large-v3-turbo-zh-8bit`, 0.87 GB, is the obvious
candidate; not downloaded).

### TTS — `/v1/audio/speech`

Two, both driven by `voice` alone (no `instructions`, no `ref_audio`):

- `Qwen3-TTS-CustomVoice` *(default)*: 9 voices, the one every caller is configured for.
- `Ming-3.0-tts-0.5B-8bit` (added 2026-12-06): 36 voices with Chinese names (`灵小安`, `灵朗`, …; full list from
  `/v1/audio/voices`), **1.4–2.1× faster** and flat across input length — 3.6× real time at 188 and 760 characters on
  omlx 0.8.5 — at the same ASR round-trip CER. Naturalness is unscored: listen before switching a caller. Callers
  configured with Qwen voice names must be repointed to use it.
  [Report](./benchmarks/m2pro-generation-stack-20261206.md#1-tts-omlx-v1audiospeech)

Qwen3-TTS **synthesis cost was superlinear in input length** on omlx 0.6.3rc2 (M2 Pro, Chinese) — milder on 0.8.5,
which measured 2.4–2.6× real time at 188 characters and 1.7–1.9× at 760:

| Input | Audio out | Synthesis | Ratio |
|---|---:|---:|---:|
| 237 chars | 47.4 s | 19.6 s | **2.42× realtime** |
| 948 chars (4×) | 199.8 s | 249.8 s (12.7×) | **0.80× realtime** |

Past ~900 characters synthesis is slower than the audio it produces. **Keep segments
short (~240 characters) and never concatenate them into one call** — ten minutes of
Chinese audio is ~12 short calls (~4 min) versus an extrapolated ~30 min as one request.
(The ~30 min figure is a two-point power-law extrapolation, not a measurement.)

## Generation models — M2 Pro

Served by **mlx-serve** on `:11234` ([serving.md](./serving.md#mlx-serve-image-video-music)), stored in
`~/.mlx-serve/models/<org>/<repo>` — not under `models/`, so omlx never sees them. Pull with
`make mlxserve-pull MLXS_REPO=org/repo`. Numbers: [performance.md](./performance.md#generation-workloads-on-the-m2-pro).

| Model (mlx-serve id) | Endpoint | Disk / resident | Use it for |
|---|---|---|---|
| `ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit` | `/v1/images/generations` | 9.8 GB / 15.8 GB | **Default image model.** 8 steps baked into the checkpoint, ~2 min per 1024² image. The only model here that renders Chinese (and English) text correctly. Needs mlx-serve's 17 GB budget |
| `Runpod/FLUX.2-klein-4B-mflux-4bit` | `/v1/images/generations` | 4.3 GB / 4.3 GB | Fast drafts: 4 steps, ~40 s per 1024² image. **Garbles any Chinese text** |
| `ddalcu/ACE-Step-1.5-XL-Turbo-MLX-Serve-8bit` | `/v1/audio/music-generations` | 6.6 GB / 6.6 GB | Music with or without lyrics (Chinese works), 60 s in ~18 s |

Removed 2026-12-07: the **Qwen-Image-2.1 base** (`mlx-community/Qwen-Image-2.1-MLX-4bit`, 9.8 GB; 40 steps ≈ 9.6 min
per image — pull it back if Turbo's 8-step look is ever not enough), and the **stable-diffusion.cpp** files
(`bin/`, `models-sd/`), which ran the same FLUX.2-klein 1.9× slower than mlx-serve. `make sd-install sd-model-download`
restores them.

### Video — ltx-2-mlx (CLI, not a server)

Video runs only through **ltx-2-mlx** (`make ltx-install`, `make ltx-model-download`, `make ltx-generate`), whose
`--low-ram` streams the transformer from SSD instead of holding it resident. Weights live in `models-ltx/` —
not `models/`, which omlx scans. Both repos are gated (auto-approved licence on each page; needs a token that may
read gated repos). Numbers: [performance.md](./performance.md#generation-workloads-on-the-m2-pro).

| Weights (`models-ltx/`) | Disk / peak | Use it for |
|---|---|---|
| `dgrauet__ltx-2.5-mlx-q8` + `Lightricks__LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler` | 69.6 GB + 0.3 GB / ~15 GB Metal | Text- or image-to-video with audio at 768×512, up to ~6 s per generation: `--dfr` (default, most detail) or `--distilled` + `LTX2_COMPUTE_DTYPE=float16` (2.2× faster, held up on 2D anime prompts). Run it while mlx-serve has no model resident |

Holding a video model resident does not fit: mlx-serve's LTX-2.5 pack (~25.6 GB resident) and mlx-video's Wan2.2
TI2V-5B (37.5 GB footprint, ~67 min per 5 s clip) were both deleted. See the rejected list.

**Smaller or animation-specific models — surveyed 2026-12-09, none installed or measured here.** The numbers are the
publishers' own; nobody has published M1–M3 timings for them.

| Model | Size | Published speed | Status |
|---|---|---|---|
| `FastVideo/FastMetal-1.3B-QAD` (Hao AI Lab, 2026-08: Wan2.1-T2V-1.3B as a 3-step DMD2 student, native MLX, Apache-2.0) | 13.4 GB download, 3.9 GiB peak | 5 s at 480p (81 frames): 110 s on an M4 Max, 45 s in fast mode (diffuses every 2nd frame, RIFE fills the rest); 156 s / 58 s on a 10-core MacBook Air M5 | The candidate to measure next against LTX `--distilled`. No audio, text-to-video only (no image anchor for a character), 480p. Small enough to run beside a model mlx-serve holds resident |
| `FastVideo/FastMetal-5B-QAD` (Wan2.2-TI2V-5B, same recipe) | 19.5 GB, 9.3 GiB peak at 704×1280 | 151 s on an M4 Max, 47 s fast; 200 s / 91 s on the M5 Air | Untested; the maintained MLX form of the `FastWan2.2-TI2V-5B` idea in the rejected list |
| `mlx-community/FastFrames-S-bf16-mlx` (Apple, 1.3B, also Wan2.1-based) | ~15 GB, ~11 GB peak | 832×480, 81 frames at 16 fps in 55–61 s on an M3 Max | Skip: Apple ML Research licence (research only, no commercial use); FastMetal-1.3B covers the same size under Apache-2.0 |
| Index-AniSora V3 (Bilibili, Wan2.1-I2V-14B), AnimeGen T2V / I2V (Wan2.2-A14B) | 14B | — | The anime-specific models are all 14B: Wan2.2's 5B already swaps here, and FastMetal lists its own 14B for 36 GB+ Macs |

## Endpoint requirements

### `/v1/embeddings` and `/v1/rerank` need two different models

A reranker is a SequenceClassification model. Pointing `/v1/rerank` at an
embedding model returns HTTP 400 `"is not a reranker model"`. (Neither machine keeps a reranker now — on the M2 Pro
none beat the embedding alone, [see above](#reranker--v1rerank); the commands below are how to add one back.)

```bash
make model-download MODEL_REPO=mlx-community/Qwen3-Embedding-4B-4bit-DWQ   # /v1/embeddings
make model-download MODEL_REPO=mlx-community/Qwen3-Reranker-0.6B-4bit      # /v1/rerank
make omlx-restart

curl -s localhost:8000/v1/embeddings -H 'Content-Type: application/json' \
  -d '{"model":"mlx-community__Qwen3-Embedding-4B-4bit-DWQ","input":["你好","world"]}'
curl -s localhost:8000/v1/rerank -H 'Content-Type: application/json' \
  -d '{"model":"mlx-community__Qwen3-Reranker-0.6B-4bit","query":"什么是苹果芯片","documents":["Apple Silicon is an ARM SoC","香蕉是一种水果"]}'
```

### `/v1/audio/transcriptions` trusts the filename's extension

A WAV uploaded as `something.mp3` returns **HTTP 200 with empty `text`** — from Qwen3-ASR and FireRedASR2 alike.
omlx names its temp file after the upload and the decoder goes by the extension. Send the real extension.

### `/v1/audio/speech` has no `default` voice

Valid values for Qwen3-TTS: `serena, vivian, uncle_fu, ryan, aiden, ono_anna, sohee, eric, dylan`; Ming-3.0-tts has
its own 36 (`GET /v1/audio/voices`). Passing `"default"` returns 500.

### Helper models must be hidden

Set `model.hide_helper_models: true` in `~/.omlx/settings.json` (omlx defaults
it to `false`). Otherwise a downloaded speculative-decoding drafter is
discovered as `type: llm` and **listed in `/v1/models` as a selectable chat
model** — it will fail if a client picks it. Drafters are detected by
`HELPER_CONFIG_MODEL_TYPE_SUFFIXES = ("_assistant", "_mtp")`. **The M5 does not set
this flag**, so a standalone drafter on disk there would be listed.

### omlx also discovers models from the HF hub cache

`~/.omlx/settings.json` points `model_dirs` at this repo's `models/` only, but
`/v1/models` can still list things that are not there. After deleting
`chatterbox-multilingual-v3`, `/v1/models` still advertised
`mlx-community--S3TokenizerV2` — note the `--`, HF-cache naming rather than this
repo's `__`. It was 472 MB of real blobs in `~/.cache/huggingface/hub/`, pulled at
runtime by chatterbox rather than by `make model-download`. After removing a model,
check both locations:

```bash
du -sh ~/.cache/huggingface/hub/models--*/ | sort -h   # real blobs stand out; metadata stubs are 4.0K
curl -s localhost:8000/v1/models | python3 -c 'import json,sys;[print(m["id"]) for m in json.load(sys.stdin)["data"]]'
```

## Context length

Qwen3.x and Gemma 4 QAT are 262,144 tokens (256k; `config.json`
`text_config.max_position_embeddings`); Inkling 2 Mini and Qwen4-35B-A3B advertise 1M.
omlx respects the model config and loads that window automatically.

## Checking whether a local snapshot is stale

`make model-download` writes HF metadata under `<model_dir>/.cache/huggingface/`.
The first line of any `*.metadata` file is the commit hash the snapshot came
from, so it can be compared against the repo's current HEAD without
re-downloading anything:

```bash
for d in models/*/; do
  local_rev=$(head -1 "$(find "$d.cache/huggingface" -name '*.metadata' | head -1)" 2>/dev/null)
  repo="mlx-community/$(basename "$d" | sed 's/^mlx-community__//')"
  remote_rev=$(curl -s "https://huggingface.co/api/models/$repo" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("sha",""))')
  [ "$local_rev" = "$remote_rev" ] && echo "current  $repo" || echo "STALE    $repo"
done
```
