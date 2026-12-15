# Models — M2 Pro

What is installed on the **M2 Pro MacBook** (32 GB, 200 GB/s), and what was tried and
rejected on it. Checked 2026-12-12. Naming, the per-endpoint rules and the other machines'
catalogs are in [models.md](./models.md); speed numbers are in [performance.md](./performance.md).

The M2 Pro holds **no chat model** since 2026-12-06 (generation-only — see
[AGENTS.md](../AGENTS.md#the-machines)); its image and music models are not under
`models/` either, see [Generation models](#generation-models).

**One model per type (the user's rule, 2026-12-12):** one embedding, one ASR, one image, one music, one video and one
image → SVG model. A better model **replaces** the incumbent; it never sits beside it. Run the A/B, then delete the
loser. **The one exception is TTS, which keeps two** — Qwen3-TTS and Ming-3.0-tts, by the user's call the same day
(Ming was removed that morning and reinstated hours later).

## On disk (omlx, `models/`)

| Model dir | Quantization | Size | Context | Notes |
|---|---|---|---|---|
| `mlx-community__Qwen3-Embedding-4B-4bit-DWQ` | DWQ-4bit | ~2.1 GB | — | **Embedding** (2560-dim), the text default. Send queries with the `Instruct: …\nQuery: …` prefix (+3.6 nDCG@10 on English, *measured here*). [Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank) |
| `mlx-community__Qwen3-ASR-1.7B-8bit` | 8bit | ~1.9 GB | — | **ASR** (`/v1/audio/transcriptions`); better multilingual/Chinese than `parakeet-tdt-0.6b-v3` |
| `mlx-community__Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` | 8bit | ~2.9 GB | — | **TTS** (`/v1/audio/speech`) — see the [voice list](./models.md#v1audiospeech-has-no-default-voice) |
| `mlx-community__Ming-3.0-tts-0.5B-8bit` | 8bit | ~1.5 GB | — | **Second TTS**, kept as the exception to one-per-type: 36 Chinese-named voices, ~3.5× real time. Rev `d0d1da6f`; reinstated 2026-12-12 with `ttl_seconds: 900` |

**Removed from the M2 Pro 2026-12-07 — unused, not rejected; re-download if a need appears:** `Qwen3-VL-Embedding-2B-8bit` and `Qwen3-VL-Reranker-2B-8bit` (image/document retrieval, never tested here), `FireRedASR2-AED-mlx` (dialect ASR, see below), the Qwen-Image-2.1 base and the stable-diffusion.cpp files (see [Generation models](#generation-models)). The M2 Pro has **no `/v1/rerank` model** at all.

### Tried and rejected — do not retry blind

| Candidate | Why not |
|---|---|
| `Qwen3.6-35B-A3B` `-4bit` / `-4bit-DWQ` | No gain on the M2 Pro (all three formats tie). Use `nvfp4` |
| Non-QAT `gemma-4-26b-a4b-it-nvfp4` | Superseded by the QAT build |
| `Qwen3.8-27B` (`mxfp4`, `nvfp4`, `4bit`, + `MTP-*` drafters) | Dense, so 4–5× slower than the MoE on the M2 Pro. `-8bit`/`-mxfp8`/`-bf16` exceed the 32 GB wired limit. Report: [M2 Pro](./benchmarks/m2pro-qwen38-27b-mxfp4-mtp-20260816.md) |
| `Qwen3.6-35B-A3B-OptiQ-4bit` | +1.7 GB of core weights, and its speedup rides on an `optiq/mtp.safetensors` sidecar omlx cannot load. No mlx-community Qwen3.6-35B-A3B quant ships MTP tensors |
| DFlash drafter (`z-lab/Qwen3.6-35B-A3B-DFlash`) | −19…−29% on the M2 Pro; never tested on the M5 |
| Gemma 4 assistant drafter (`…-qat-assistant-nvfp4`) | −12% on the M2 Pro |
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
| `ddalcu/MiniMax-H3-Image-MLX-Serve-4bit` | **Measured 2026-12-12, not kept (user's choice, one-per-type rule).** It fits (15.3 GB MLX peak under mlx-serve's 19 GB) and it beat Qwen-Image on prompt-following, Chinese text (风 where Qwen-Image drew 風) and photographic detail. But it takes 247 s per 1024² image against 119 s, because it always works on a 2048² canvas, so a 2048² image costs the same. It is also 34 GB on disk, under a licence that excludes the EU, UK, Korea and USA. Revisit it if 2048² output or multi-reference editing becomes the need. [Report](./benchmarks/m2pro-image-qwen-vs-minimax-20261212.md) |

## Small models — embeddings, rerank, ASR, TTS

**The constraint that applies to all of them:** on the M2 Pro omlx shares the 27 GB GPU
wired limit with the generation servers, so it is capped at **8 GB**
(`memory_guard_tier: custom`, `memory_guard_custom_ceiling_gb: 8.0` in `settings.json`,
since 2026-12-09 — 10 GB from 2026-12-06; mlx-serve gets the other 19) and the rest is left for one image or music model at a time. **Every small model on the M2 Pro carries `ttl_seconds: 900`** — in `~/.omlx/model_settings.json`, **not** in `settings.json` (an earlier note claiming the TTLs were not in force had checked the wrong file; corrected 2026-08-25). Add one whenever you add a small model, and treat "which model" as also meaning "how often will it be paged back in".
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
query instruction alone; the best, Qwen3-Reranker-4B, costs ~9.5 s per 20-passage query on the M2 Pro and did not fit
omlx's cap comfortably even at 10 GB (it is 8 GB since 2026-12-09). [Eval](./benchmarks/m2pro-generation-stack-20261206.md#6-search-omlx-v1embeddings--v1rerank)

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

Two — the only type with more than one model on this box (the user's call, 2026-12-12).

- `Qwen3-TTS-CustomVoice`, with 9 voices, driven by `voice` alone (no `instructions`, no `ref_audio`). Every
  existing caller is configured for it.
- `Ming-3.0-tts-0.5B-8bit`, with 36 voices with Chinese names (`灵小安`, `灵朗`, …). It is **1.4–2.1× faster**, flat
  across input length (3.6× real time at 188 and 760 characters on omlx 0.8.5), at the same ASR round-trip CER.
  Naturalness was never scored.
  [Report](./benchmarks/m2pro-generation-stack-20261206.md#1-tts-omlx-v1audiospeech)

Ming was installed 2026-12-06, removed on the morning of 2026-12-12 under the one-per-type rule and reinstated the
same day at the same revision. The reinstall check (omlx 0.8.5) synthesised a 37-character Chinese sentence into 8.1 s
of 44.1 kHz audio in 2.4 s warm (~3.4× real time). Qwen3-ASR transcribed it back exactly, except that it heard the
English name "Ming" as 命.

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

## Generation models

Served by **mlx-serve** on `:11234` ([serving.md](./serving.md#mlx-serve-image-video-music)), stored in
`~/.mlx-serve/models/<org>/<repo>` — not under `models/`, so omlx never sees them. Pull with
`make mlxserve-pull MLXS_REPO=org/repo`. Numbers: [performance.md](./performance.md#generation-workloads-on-the-m2-pro).

| Model (mlx-serve id) | Endpoint | Disk / resident | Use it for |
|---|---|---|---|
| `ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit` | `/v1/images/generations` | 9.8 GB / 15.8 GB | **Default image model.** 8 steps baked into the checkpoint, ~2 min per 1024² image (119.1 s re-measured 2026-12-12). Kept over MiniMax-H3-Image that day: 2.1× faster at 1024², a quarter of the disk ([report](./benchmarks/m2pro-image-qwen-vs-minimax-20261212.md)). The only model here that renders Chinese (and English) text correctly. Needs mlx-serve's 19 GB budget (at 17 the preflight refuses it: it wants ~18.8 GB free) |
| `ddalcu/ACE-Step-1.5-XL-Turbo-MLX-Serve-8bit` | `/v1/audio/music-generations` | 6.6 GB / 6.6 GB | Music with or without lyrics (Chinese works), 60 s in ~18 s |

Removed 2026-12-07: the **Qwen-Image-2.1 base** (`mlx-community/Qwen-Image-2.1-MLX-4bit`, 9.8 GB; 40 steps ≈ 9.6 min
per image — pull it back if Turbo's 8-step look is ever not enough), and the **stable-diffusion.cpp** files
(`bin/`, `models-sd/`), which ran the same FLUX.2-klein 1.9× slower than mlx-serve. `make sd-install sd-model-download`
restores them.

Removed 2026-12-09: **FLUX.2-klein-4B** (`Runpod/FLUX.2-klein-4B-mflux-4bit`, 4.3 GB; 4-step drafts in ~40 s per
1024² image, but it garbles any Chinese text). `make mlxserve-pull MLXS_REPO=Runpod/FLUX.2-klein-4B-mflux-4bit`
restores it.

### Video — ltx-2-mlx (CLI, not a server)

Video runs only through **ltx-2-mlx** (`make ltx-install`, `make ltx-model-download`, `make ltx-generate`), whose
`--low-ram` streams the transformer from SSD instead of holding it resident. There is no video server that fits this
box — **ltx-serve** (`:11235`) is a thin wrapper that puts the CLI behind OpenAI's `/v1/videos`, and it is what the
homelab gateway calls ([serving.md](./serving.md#ltx-serve-video-over-http-11235)). Weights live in `models-ltx/` —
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

### Image → SVG — Unlimited-SVG (CLI, not a server)

Added 2026-12-12. It redraws an image as structured, editable SVG: shapes, gradients, and labels as `<text>`.
Image in, SVG code out. It is **not** text-to-SVG. Numbers:
[performance.md](./performance.md#generation-workloads-on-the-m2-pro) ·
[report](./benchmarks/m2pro-unlimited-svg-20261212.md).

| Weights (`models-svg/`) | Disk / peak | Use it for |
|---|---|---|
| `dennny123__Unlimited-SVG-mlx-8bit` (rev `943c534e`; 8-bit MLX of `baidu/Unlimited-SVG`, DeepSeek-OCR architecture, 3.3B total / ~0.5B active) | 3.9 GB / 5.3 GB MLX peak | Diagrams, charts, logos, UI: near-exact in ~10 s, with editable labels. Photos: ~100 s for a 13k-token trace, use `--temperature 0.6`; **small CJK text comes back as made-up glyphs** |

```bash
M=models-svg/dennny123__Unlimited-SVG-mlx-8bit
uv run --no-project --python 3.12 --with mlx-vlm==0.8.1 --with pillow \
  python $M/infer_mlx.py input.png --model $M --out output.svg --temperature 0   # 0.5–0.8 for photos
```

- **Keep it out of `models/`.** omlx scans that directory at startup. Its bundled mlx-vlm 0.8.1 can load this
  checkpoint, but only at the default 1024 px tiled view, and the chat API cannot pass the 2048 px single view the
  model was trained on.
- **Isolated runtime:** it needs mlx-vlm 0.8.1, and the project venv pins 0.6.3. `uv run --no-project --with` keeps
  that out of `uv.lock`. `infer_mlx.py` and `sam_chunked_attention.py` come from the model repo (read 2026-12-12).
  The second one keeps the 2048 px SAM encoder from building a >6 GB attention bias per layer.
- **The output canvas is the padded square,** 1024×1024 for the 2048 view. Crop the `viewBox` to the input's aspect
  ratio to drop the gray pad.
- **Memory:** ~5.3 GB, outside both the omlx and mlx-serve budgets (8 + 19 = 27 GB). Like video, run it while
  mlx-serve holds no image model.
- The same quantization also exists as `Xylolabs/Unlimited-SVG-MLX-8bit`, which publishes an accuracy table against
  bf16 (8-bit: KL 0.005, top-1 96.3%, 8/8 valid SVGs; 4-bit: top-1 92.8%). dennny123's build was picked for its
  chunked-attention script and its published peak memory.

## Newer versions — checked 2026-12-12

Every installed repo's local snapshot revision matches its current Hugging Face `sha`, so no installed model has a
newer upload. Newer *models* do exist. Under the one-per-type rule, each one is judged as a replacement:

| Installed | Newer candidate | Verdict |
|---|---|---|
| Qwen3-Embedding-4B DWQ | `google/embeddinggemma-2` (2026-10; mlx-community 8-bit, 1.2 GB, 768-dim, text + image + audio + video) | **Keep the incumbent.** Its multilingual MTEB v2 is 61.4, against 69.45 for Qwen3-Embedding-4B (both vendor numbers). It is only worth it if multimodal search is ever needed. Qwen has released no newer embedding model |
| Qwen3-ASR-1.7B | — | **Keep.** Qwen has released no successor (`Qwen3-ASR-1.7B-hf`, 2026-06, is by its name a transformers-format repackaging of the same model). The newer MLX ASR uploads (`nemotron-labs-unified-asr-0.6b`, `Ming-3.0-asr-tiny`, `VibeVoice-ASR-Streaming-7B`) are untested here; none claims better Chinese |
| Qwen3-TTS-CustomVoice + Ming-3.0-tts | — | **Keep both** (TTS is the one-per-type exception). No newer Qwen TTS; Ming's repo is at its newest revision |
| Qwen-Image-2.1-Turbo 4-bit (mlx-serve) | `ddalcu/MiniMax-H3-Image-MLX-Serve-4bit` (2026-11-19; 33B DiT, 6 steps, no CFG, text-to-image + editing with up to 16 references) | **A/B run 2026-12-12, Qwen-Image kept.** MiniMax won on quality and fit in memory (15.3 GB peak), but it was 2.1× slower at 1024² (247 s vs 119 s) and 3.5× the disk; deleted. Qwen-Image-2.1 is still Qwen's newest. [Report](./benchmarks/m2pro-image-qwen-vs-minimax-20261212.md) |
| ACE-Step 1.5 XL-Turbo (mlx-serve) | — | **Keep.** Still the newest ACE-Step. `ddalcu/HeartMuLa-3B-MLX-Serve-8bit` (2026-11-27) is a new music model, untested |
| LTX-2.5 q8 (ltx-2-mlx) | — | **Keep.** Still Lightricks' newest base model; newer uploads are LoRAs. FastMetal remains the untested speed alternative ([Video](#video--ltx-2-mlx-cli-not-a-server)) |
| Unlimited-SVG 8-bit | — | Installed 2026-12-12 at the newest revision |
