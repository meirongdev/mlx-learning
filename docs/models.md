# Models

What is on disk, the per-endpoint rules that aren't obvious from the omlx API, and
the models already tried and rejected. Operational setup is in
[serving.md](./serving.md); speed numbers are in [performance.md](./performance.md).

## Per-machine catalogs

What is installed — and what was tried and rejected — is recorded **per machine, one file
each**, so a session on one box never edits another box's notes and the three never conflict
on merge. **Edit only your own machine's file.** A verdict goes in the file of the machine it
was measured on; a result that spans machines is split by sentence, each file keeping its own
part. This file holds only what is true on every machine.

| Machine | File | Holds |
|---|---|---|
| M2 Pro MacBook (32 GB) | [models-m2pro.md](./models-m2pro.md) | Generation-only since 2026-12-06: omlx ASR / TTS / embeddings, mlx-serve image + music, ltx-2-mlx video |
| M5 MacBook Pro (32 GB) | [models-m5.md](./models-m5.md) | Chat/VLM via omlx: Inkling 2 Mini (default), Qwen4-35B-A3B 4bit |
| M5 Max (128 GB) | [models-m5max.md](./models-m5max.md) | Qwen4-35B-A3B oQ4e-mtp; other models not catalogued |

Before downloading anything new, read omlx's own architecture support
(`omlx.model_discovery`) instead of assuming — several well-rated candidates fail it.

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

## Endpoint requirements

### `/v1/embeddings` and `/v1/rerank` need two different models

A reranker is a SequenceClassification model. Pointing `/v1/rerank` at an
embedding model returns HTTP 400 `"is not a reranker model"`. (The M2 Pro keeps no reranker now — none beat the
embedding alone, [see its notes](./models-m2pro.md#reranker--v1rerank); the commands below are how to add one back.)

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

Valid values for Qwen3-TTS: `serena, vivian, uncle_fu, ryan, aiden, ono_anna, sohee, eric, dylan`; Ming-3.0-tts (off the M2 Pro
since 2026-12-12) has its own 36 (`GET /v1/audio/voices`). Passing `"default"` returns 500.

### Helper models must be hidden

Set `model.hide_helper_models: true` in `~/.omlx/settings.json` (omlx defaults
it to `false`). Otherwise a downloaded speculative-decoding drafter is
discovered as `type: llm` and **listed in `/v1/models` as a selectable chat
model** — it will fail if a client picks it. Drafters are detected by
`HELPER_CONFIG_MODEL_TYPE_SUFFIXES = ("_assistant", "_mtp")`. A machine that does
not set it says so in its own file.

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
