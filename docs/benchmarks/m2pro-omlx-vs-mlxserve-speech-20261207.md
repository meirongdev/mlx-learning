# Can mlx-serve replace omlx on the M2 Pro? Speech and embeddings — 2026-12-07

**Host**: Apple M2 Pro, 32 GB, 200 GB/s (`make detect-machine`); battery 100% charged, Low Power Mode off.
**Servers**: omlx **0.8.5** (Homebrew) vs mlx-serve **26.12.2** (`ddalcu/mlx-serve`), both running, one request at a
time. **Same weights**: the four omlx model directories were symlinked into `~/.mlx-serve/models/mlx-community/` for the
test and removed afterwards. Each model was warmed up on each server before timing.

**Question**: once the M2 Pro became generation-only, omlx serves just four models (Qwen3-TTS CustomVoice,
Ming-3.0-tts, Qwen3-ASR-1.7B, Qwen3-Embedding-4B). mlx-serve, already running for image and music, lists all four
families. Could one server do everything?

## Verdict

**Not as a drop-in: keep omlx.** mlx-serve runs all four models correctly — identical embeddings, identical
transcripts, intelligible speech — and is faster on Qwen3-TTS. But its audio I/O is **WAV only**, and both homelab
speech callers speak mp3:

| Caller (homelab) | Sends / expects | omlx | mlx-serve |
|---|---|---|---|
| STT — `content_core` → `atranscribe()` | 10-minute chunks **re-encoded to mp3** | ✅ | ❌ HTTP 400 `` `file` must be a WAV file `` |
| TTS — `podcast_creator` → esperanto `agenerate_speech()` | default `response_format: "mp3"` | ✅ real MPEG (`ff f3…`) | Qwen3-TTS: **WAV bytes returned silently**; Ming: ❌ HTTP 400 `'response_format' must be "wav"` |

Switching would also orphan the homelab's omlx monitoring (Prometheus `omlx-status` job and the `stats.json`
textfile exporter) and would need a LaunchAgent, since mlx-serve is not a Homebrew service here. Revisit if mlx-serve
gains mp3 in and out, or if the callers move to WAV.

## Results

| Test | omlx 0.8.5 | mlx-serve 26.12.2 |
|---|---|---|
| ASR, 8-min zh/en clip as 16 kHz WAV (Qwen3-ASR-1.7B) | 30.8 s, 0.71% error | **28.2 s**, 0.71% error (same 3,190-char transcript length) |
| ASR, same clip as mp3 (production shape) | 32.1 s, 0.65% error | refused (400) |
| Qwen3-TTS, zh ~110 chars / en ~280 chars | 2.29× / 2.40× real time | **3.03× / 3.04×** real time |
| Ming-3.0-tts, zh / en | **3.40×** / 3.50× real time | 3.12× / 3.46× real time |
| TTS round trip (output → omlx Qwen3-ASR), all four voices × both servers | 0.0% error | 0.0% error |
| Embeddings, 40 short texts, one per request | **9.62 texts/s** | 5.23 texts/s |
| Embeddings, the same 40 in one request | (slower when batched — see performance.md) | **11.12 texts/s** |
| Embedding parity (cosine, omlx vs mlx-serve vectors) | — | min **0.99987**, mean 0.99998 — retrieval results would be identical |

One run per cell; treat differences under ~10% as noise. Voices: Qwen3-TTS `vivian` (zh) / `ryan` (en); Ming `灵小安` /
`US_Emma`.

## Reproduce

Harness lived in the session scratchpad, not committed. Shape: link `models/mlx-community__<name>` to
`~/.mlx-serve/models/mlx-community/<name>`, `POST /v1/models/rescan`, then send the same requests to both servers.
mlx-serve model ids are `org/repo` (`mlx-community/Qwen3-ASR-1.7B-8bit`); omlx's are the directory names. The ASR clip
is `artifacts/audio-ab-20261206/asr/full.mp3` (gitignored), converted with `ffmpeg -ac 1 -ar 16000 -f wav`.
mlx-serve's `/v1/models/rescan` adds models but does not drop removed ones — restart it after taking a model away.
