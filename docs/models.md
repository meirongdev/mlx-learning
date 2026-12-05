# Models

What is on disk, the per-endpoint rules that aren't obvious from the omlx API, and
a one-line-each list of models already tried and rejected. Operational setup is in
[serving.md](./serving.md); speed numbers are in [performance.md](./performance.md).

## Naming

Model directories are `models/<HF repo with / replaced by __>`, and that same
slug is the `model` field in API requests:

```
mlx-community/Qwen3.6-35B-A3B-nvfp4  →  models/mlx-community__Qwen3.6-35B-A3B-nvfp4
                                     →  {"model": "mlx-community__Qwen3.6-35B-A3B-nvfp4"}
```

Preserve this so multiple models coexist under `models/`. omlx auto-discovers
every subdirectory at startup — drop a model in and `make omlx-restart`
(it does **not** rescan live).

## Catalog

On disk per machine. **M5** was checked against `models/` on 2026-12-05; the **M2 Pro**
column was last checked on 2026-08-22. Speed numbers live in
[performance.md](./performance.md), not here.

| Model dir | Quantization | Size | Context | On disk | Notes |
|---|---|---|---|---|---|
| `mlx-community__Inkling-2-Mini-oQ4e-mtp` | oQ4e (NVFP4 + affine 4/8-bit, ~4.9 bpw) | ~16.9 GB incl. 0.64 GB DSpark drafter | 1M | **M5** | **M5 default (chat/VLM).** Looped MoE VLM (`inkling2_loop`, 26.4B total / 3.4B active), needs omlx ≥ 0.8.1; the drafter attaches automatically (`mtp_enabled`). A **thinking model**: ~96% of tokens are reasoning at default effort — **pass `reasoning_effort: low`**; `off` does not reliably stop it. Admission 17.16 GB — **load can fail with HTTP 507** when other apps hold RAM. [Report](./benchmarks/m5-inkling2-mini-20261130.md) |
| `mlx-community__Qwen4-35B-A3B-4bit` | affine 4-bit, gs 64 | ~32 GB disk (19.74 backbone + 11.52 n-gram + 0.89 vision) | 1M | **M5** | `qwen4_moe` VLM, 56.8 B stored / ~3 B active, of which a 20.5 B **n-gram embedding table** that must stay on SSD — set `qwen4_ple_ssd_offload: true` **and** `trust_remote_code: true` in `model_settings.json` (the tokenizer ships as Python); needs omlx ≥ 0.8.5. Resident with offload 19.7 GB, admission 20.18–20.38 GB — **refused (HTTP 507) until five memory-heavy apps were quit**. No MTP head. Thinking model, default `reasoning_effort: high`. Smoke-tested only (text, image, 4.9k-token retrieval); no quality eval. [Report](./benchmarks/m5-qwen4-35b-a3b-20261205.md) |
| `ornith-ai__Ornith-1.5-35B-A3B-MLX-4bit` | affine 4-bit, gs 64 | ~18.5 GB | 262k | M2 Pro | **The M2 Pro's omlx default since 2026-08-25** (unpinned), with a `:fast` profile — [serving.md](./serving.md#defaults-pinning-and-fallback-are-three-different-flags). `qwen3_5_moe`, 256 experts / 8 active; faster decode than Qwen3.6, slower prefill. **Text-only** (the conversion ships no `visual.*` weights). Declares `mtp_num_hidden_layers: 1` but ships **no `mtp.*` weights**, so it cannot speculate. Thinking needs no config: `reasoning_content` is split out of `content`, and `enable_thinking: false` really does stop it (59 → 3 output tokens on `17*23`) — but the no-thinking path gets multi-step questions wrong. `/v1/completions` works (streaming, `stop`, prompt arrays), but **`echo` and `logprobs` are silently ignored** and it has no `reasoning_content` channel, so `<think>` lands inline in `text` |
| `mlx-community__Qwen3.6-35B-A3B-nvfp4` | NVFP4 | ~19 GB | 256k | M2 Pro | **M2 Pro's fastest-prefill chat model and the Makefile's `MODEL_REPO`; was the omlx default until 2026-08-25** — pick it explicitly for long-prompt work. A VLM (`Qwen3_5MoeForConditionalGeneration`; the HF index carries 333 `vision_tower` tensors). Thinking on by default — see [serving.md](./serving.md#thinking-control) |
| `mlx-community__gemma-4-26B-A4B-it-qat-nvfp4` | QAT NVFP4 | ~15 GB | 256k | M2 Pro | Gemma 4 VLM; QAT = better quality at 4-bit. Runs on omlx and vllm-mlx 0.3.0+. Deleted from the M5 on 2026-12-05 — re-download to run a Gemma arm there |
| `mlx-community__Qwen3-Embedding-4B-4bit-DWQ` | DWQ-4bit | ~2.1 GB | — | M2 Pro | **Embedding** (2560-dim), the text default |
| `mlx-community__Qwen3-Embedding-8B-4bit-DWQ` | DWQ-4bit | ~4.0 GB | — | M2 Pro | **Embedding** (4096-dim) |
| `mlx-community__Qwen3-VL-Embedding-2B-8bit` | 8bit | ~2.5 GB | 32k | M2 Pro | **Multimodal embedding** (2048-dim, `qwen3_vl`) — a new capability, not a text replacement |
| `mlx-community__Qwen3-Reranker-0.6B-4bit` | 4bit | ~0.4 GB | — | M2 Pro | **Reranker** (`/v1/rerank`). An embedding model will not do |
| `mlx-community__Qwen3-VL-Reranker-2B-8bit` | 8bit | ~2.5 GB | 32k | M2 Pro | **Multimodal reranker** (`qwen3_vl`) |
| `mlx-community__Qwen3-ASR-1.7B-8bit` | 8bit | ~1.9 GB | — | M2 Pro | **ASR** (`/v1/audio/transcriptions`); better multilingual/Chinese than `parakeet-tdt-0.6b-v3` |
| `mlx-community__Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` | 8bit | ~2.9 GB | — | M2 Pro | **TTS** (`/v1/audio/speech`) — see the voice list below |

The M5 currently has no embedding, rerank, ASR or TTS model, so those endpoints
there need a download first.

### Tried and rejected — do not retry blind

| Candidate | Why not |
|---|---|
| `Qwen3.6-35B-A3B` `-4bit` / `-4bit-DWQ` | No gain on the M2 Pro (all three formats tie); DWQ is slower on the M5 and much slower on vllm-mlx. Use `nvfp4` |
| Non-QAT `gemma-4-26b-a4b-it-nvfp4` | Superseded by the QAT build |
| `Qwen3.8-27B` (`mxfp4`, `nvfp4`, `4bit`, + `MTP-*` drafters) | Dense, so 4–5× slower than the MoE on the M2 Pro. On the M5 the `mxfp4` + `MTP-mxfp4` drafter pair wins +41–98% (best bare format; start there) but is still far below MoE speed; deleted from the M5 2026-12-04 once Inkling became its default. `-8bit`/`-mxfp8`/`-bf16` exceed the 32 GB wired limit. Reports: [M2 Pro](./benchmarks/m2pro-qwen38-27b-mxfp4-mtp-20260816.md), [M5](./benchmarks/m5-qwen38-27b-mxfp4-mtp-20260817.md) |
| `Qwen3.6-27B-4bit` (dense) | ~4.4 tok/s on the M5. `nvidia/Qwen3.6-27B-NVFP4` is a CUDA ModelOpt checkpoint that no MLX runtime can load |
| `Qwen4-35B-A3B-oQ4e-mtp` | Slower than the plain 4bit even with MTP on (45.33 / 46.68 vs 50.75 tok/s), 1.5–2 GB bigger, loads intermittently, and needs `xgrammar` (the default Homebrew omlx omits it; `--with-grammar` pulls ~2 GB of torch) |
| `Qwen3.6-35B-A3B-OptiQ-4bit` | +1.7 GB of core weights, and its speedup rides on an `optiq/mtp.safetensors` sidecar omlx cannot load. No mlx-community Qwen3.6-35B-A3B quant ships MTP tensors |
| DFlash drafter (`z-lab/Qwen3.6-35B-A3B-DFlash`) | −19…−29% on the M2 Pro; never tested on the M5 |
| Gemma 4 assistant drafter (`…-qat-assistant-nvfp4`) | −12% on the M2 Pro; on the M5 −0.6% general but +21.5% code. Only worth re-downloading for code-heavy Gemma work |
| `diffusiongemma-26B-A4B-it-4bit` | **A separate model, not a newer Gemma 4**: 14.3 vs 44.3 tok/s (−68%). omlx does not expose its diffusion tunables. Delete it if downloaded — a client can pick it from `/v1/models` and get 3× slower replies |
| `Mega-ASR-8bit`, `GLM-ASR-Nano-2512-8bit` | Both fail at the real caller's shape (10-minute mp3 chunks): Mega-ASR repeats from ~420 s (WER 470%), GLM-ASR truncates after ~45 s of audio (WER 92%); Qwen3-ASR holds 4.2% |
| `Qwen3-TTS-…-VoiceDesign-8bit`, `chatterbox-multilingual-v3` | No caller here can drive them: `podcast_creator` sends only `text` / `voice` / `output_file`. VoiceDesign needs `instructions` (its 500 error names the wrong field, `instruct`); chatterbox needs base64 `ref_audio` and has no built-in voices. `/v1/audio/voices` returning `{"voices": []}` is the cheapest tell for an undrivable TTS |
| `nemotron-3.5-asr-streaming`, `Irodori-TTS` (Japanese-only), `VoxCPM2`, `IndexTTS-2`, `MiMo-V2.5-ASR` | omlx cannot load or classify them (unknown or missing `model_type`) |
| `jina-reranker-v3` | CC-BY-NC-4.0 (non-commercial) |
| `DeepSeek-V4-Flash` (92.8 GB), `tencent/Hy3` (88.1 GB) | Do not fit 32 GB at any quantization |

Before downloading anything new, read omlx's own architecture support
(`omlx.model_discovery`) instead of assuming — several well-rated candidates fail it.

## Small models — embeddings, rerank, ASR, TTS

**The constraint that applies to all of them:** the M2 Pro's main model is ~19 GB and
the process ceiling is 30 GB (hard threshold 28.5 GB), so two or three small models
resident alongside it trigger eviction. **Every small model on the M2 Pro carries `ttl_seconds: 900`** — in `~/.omlx/model_settings.json`, **not** in `settings.json` (an earlier note claiming the TTLs were not in force had checked the wrong file; corrected 2026-08-25). Add one whenever you add a small model, and treat "which model" as also meaning "how often will it be paged back in".
Scores are the vendors' own unless marked *measured here*.

### Embedding — `/v1/embeddings`

| | `Qwen3-Embedding-4B-DWQ` *(default)* | `Qwen3-Embedding-8B-DWQ` | `Qwen3-VL-Embedding-2B` |
|---|---|---|---|
| Disk / dim | 2.1 GB / 2560 | 4.0 GB / 4096 | 2.5 GB / 2048 |
| Text (MMTEB) | 69.45 | **70.58** | 63.87 |
| Multimodal (MMEB-v2) | — | — | **73.2** |
| en↔zh cosine *(measured here)* | 0.68 | 0.759 | 0.789 |

**Pick:** keep 4B as the text default. 8B costs +1.9 GB for +1.13 MMTEB and doubles the
vector index — only if a retrieval eval on *your* corpus shows it mattering. VL-2B is
for image/document retrieval only — **do not repoint text search at it.**

### Reranker — `/v1/rerank`

`Qwen3-Reranker-0.6B` (0.35 GB) for text pipelines — it rides omlx's causal-LM
reranker fallback (a yes/no-logit trick) rather than a purpose-built head.
`Qwen3-VL-Reranker-2B` (2.5 GB; MMEB-v2 Retrieval 75.1, ViDoRe v3 60.8) only when
documents carry images; it brings nothing on pure text.

### ASR — `/v1/audio/transcriptions`

`Qwen3-ASR-1.7B` only. It degrades gracefully on noisy audio and holds up on 10-minute
chunks (4.2% WER, ~11× realtime on the M2 Pro). It has **no timestamps and no
streaming** — `REALTIME_STT_MODEL_TYPES = {"whisper", "voxtral_realtime"}` excludes
`qwen3_asr`, so real-time transcription needs a whisper-family model
(`mlx-community/belle-whisper-large-v3-turbo-zh-8bit`, 0.87 GB, is the obvious
candidate; not downloaded).

### TTS — `/v1/audio/speech`

`Qwen3-TTS-CustomVoice` only: 9 fixed voices, no extra inputs. **Synthesis cost is
superlinear in input length** (M2 Pro, omlx 0.6.3rc2, Chinese):

| Input | Audio out | Synthesis | Ratio |
|---|---:|---:|---:|
| 237 chars | 47.4 s | 19.6 s | **2.42× realtime** |
| 948 chars (4×) | 199.8 s | 249.8 s (12.7×) | **0.80× realtime** |

Past ~900 characters synthesis is slower than the audio it produces. **Keep segments
short (~240 characters) and never concatenate them into one call** — ten minutes of
Chinese audio is ~12 short calls (~4 min) versus an extrapolated ~30 min as one request.
(The ~30 min figure is a two-point power-law extrapolation, not a measurement.)

## Endpoint requirements

### `/v1/embeddings` and `/v1/rerank` need two different models

A reranker is a SequenceClassification model. Pointing `/v1/rerank` at an
embedding model returns HTTP 400 `"is not a reranker model"`.

```bash
make model-download MODEL_REPO=mlx-community/Qwen3-Embedding-4B-4bit-DWQ   # /v1/embeddings
make model-download MODEL_REPO=mlx-community/Qwen3-Reranker-0.6B-4bit      # /v1/rerank
make omlx-restart

curl -s localhost:8000/v1/embeddings -H 'Content-Type: application/json' \
  -d '{"model":"mlx-community__Qwen3-Embedding-4B-4bit-DWQ","input":["你好","world"]}'
curl -s localhost:8000/v1/rerank -H 'Content-Type: application/json' \
  -d '{"model":"mlx-community__Qwen3-Reranker-0.6B-4bit","query":"什么是苹果芯片","documents":["Apple Silicon is an ARM SoC","香蕉是一种水果"]}'
```

### `/v1/audio/speech` has no `default` voice

Valid values: `serena, vivian, uncle_fu, ryan, aiden, ono_anna, sohee, eric, dylan`.
Passing `"default"` returns 500.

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
