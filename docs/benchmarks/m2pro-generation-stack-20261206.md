# M2 Pro as a generation box: TTS, ASR, image, music, video, search — 2026-12-06

**Host**: Apple M2 Pro, 32 GB, 200 GB/s, `iogpu.wired_limit_mb=27648` (`make detect-machine`)
**Servers**: omlx **0.8.5** (Homebrew; bundles mlx-audio 0.6.5) for TTS / ASR / embeddings / rerank; **mlx-serve 26.12.2**
(`ddalcu/mlx-serve`, prebuilt) for image and music; stable-diffusion.cpp commit `8caa3f9` (the repo's `make sd-start`) as
the image baseline; **mlx-video 0.0.1** (`Blaizzy/mlx-video`, mlx 0.32.5) for Wan2.2.
**Power**: checked at 21:28 **after** the runs, not before each one: AC power, 100% charged, Low Power Mode off.
**Interference**: during the audio runs the omlx log shows only the homelab LiteLLM probe for the deleted Ornith model
(two requests every ~31 s, each a 404 that loads nothing). The generation runs had their server to themselves.

The day the M2 Pro stopped serving chat models ([Qwen4 report](./m2pro-qwen4-35b-a3b-20261206.md)), this is the
survey of what it should serve instead. One candidate per slot was tested against the incumbent; samples are in
`artifacts/` (gitignored) for listening and viewing.

**Update 2026-12-07**: the user cleaned the box down to what is in use. Removed since this report: FireRedASR2, the
Qwen-Image-2.1 base, the stable-diffusion.cpp files, Qwen3-Embedding-8B, Qwen3-Reranker-0.6B and the unused
Qwen3-VL-Embedding/Reranker-2B pair, plus omlx's 40 GB SSD prefix cache left by the deleted chat models. What stays:
Qwen3-TTS, Ming-3.0-tts, Qwen3-ASR and Qwen3-Embedding-4B on omlx; Qwen-Image-2.1-Turbo, FLUX.2-klein and ACE-Step on
mlx-serve. "Kept" below means kept on 2026-12-06.

## Headline

| Slot | Keep / adopt | Measured | Rejected or deferred |
|---|---|---|---|
| TTS | **Both**: Qwen3-TTS stays the default; Ming-3.0-tts 0.5B added | Ming is **1.4–2.1× faster** at equal intelligibility (ASR round-trip CER 0.3% on 760 chars for both) | — |
| ASR | **Qwen3-ASR-1.7B** stays | 0.6% error on an 8-minute mixed zh/en mp3 in **32.5 s** (14.8× real time) | FireRedASR2-AED: 0.5% error but **4.8× slower** and **no punctuation** |
| Image | **Qwen-Image-2.1-Turbo** (mlx-serve) for anything with text; **FLUX.2-klein-4B** (mlx-serve) for fast drafts | Turbo **118.8 s** per 1024² image, renders Chinese text exactly; klein **40.5 s**, **1.9× faster than the same model on sd.cpp** (76.3 s) | Qwen-Image-2.1 base: ~9.6 min per image at its default 40 steps |
| Music | **ACE-Step 1.5 XL-Turbo** (mlx-serve) | 60 s of music in **17.6 s** (3.4× real time), 6.6 GB | — |
| Video | **None on this machine** | LTX-2.5 4-bit refused (needs ~25.6 GB resident, ~29.7 GB free); Wan2.2 TI2V-5B: **~67 min** projected per 5 s 480p clip, 37.5 GB peak footprint | Both deleted |
| Search | **Qwen3-Embedding-4B** with the query instruction; **no reranker** | Instruction +3.6 nDCG@10 on English (CI [+0.9, +6.5]); 8B no measurable gain; best reranker (Qwen3-Reranker-4B) +1.5, not significant, at ~9.5 s/query | bge-reranker-v2-m3, jina-reranker-v3.5, Qwen3-Reranker-4B: deleted |

## 1. TTS (omlx, `/v1/audio/speech`)

Two Chinese texts: SHORT 188 characters, LONG 760 (five paragraphs, one request). One discarded warm-up per voice;
SHORT synthesized 3× (median), LONG 1×. Intelligibility = CER of a Qwen3-ASR round-trip on the output (CJK and
alphanumerics only).

| Model | Voice | SHORT: synth / audio | RTF | LONG: synth / audio | RTF | CER short / long |
|---|---|---:|---:|---:|---:|---|
| Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit | vivian | 21.25 s / 51.4 s | 2.42× | 102.3 s / 197.0 s | 1.93× | 1.2% / 0.3% |
| | uncle_fu | 19.99 s / 51.3 s | 2.57× | 112.3 s / 195.4 s | 1.74× | 0.6% / 0.3% |
| **Ming-3.0-tts-0.5B-8bit** | 灵小安 | 12.19 s / 43.2 s | **3.55×** | 49.6 s / 178.7 s | **3.60×** | 1.2% / 0.3% |
| | 灵朗 | 9.64 s / 35.0 s | **3.63×** | 39.3 s / 142.1 s | **3.61×** | 1.2% / 0.3% |

(RTF = audio seconds per synthesis second.) Resident: Qwen3-TTS 2.98 GB, Ming 1.41 GB.

- **Ming is faster and does not slow down on long input** (3.6× at both lengths). Qwen3-TTS drops from ~2.5× to ~1.8×
  on the long text. Ming produces less audio for the same text (it speaks faster: 灵朗 142 s vs Qwen's ~196 s), so part
  of its speed is shorter output.
- **Qwen3-TTS's long-input penalty is much milder on 0.8.5** than recorded on 0.6.3rc2 (0.80× real time at 948 chars).
  Different text and length, so not a controlled comparison.
- **Naturalness was not scored** — CER only shows both are intelligible. Listen to
  `artifacts/audio-ab-20261206/tts/*.wav` before switching any caller. Ming's 36 voices have Chinese names
  (`/v1/audio/voices`), so a caller configured with Qwen voice names keeps working only on Qwen3-TTS.

## 2. ASR (omlx, `/v1/audio/transcriptions`)

The homelab production shape: one long mp3 (libmp3lame `-q:a 4`), **no language hint**. The clip is 22 segments
synthesized by Qwen3-TTS with four voices — 16 Chinese paragraphs and 6 English ones, no repeated content — **481 s**
(production chunks are 600 s; this is past the ~420 s where Mega-ASR collapsed in the homelab eval). Scoring: Chinese
per character, English per word, punctuation dropped. 3 timed runs per model after a warm-up.

| Model | Time (3 runs) | Mixed error | zh CER | en WER | Coverage | Punctuation | Resident |
|---|---|---:|---:|---:|---:|---|---:|
| **Qwen3-ASR-1.7B-8bit** | 32.8 / 32.5 / 32.4 s | 0.6% | 0.6% | 0.7% | 99.9% | yes | 2.3–2.4 GB |
| FireRedASR2-AED-mlx | 156.0 / 155.3 / 155.3 s | 0.5% | 0.5% | 0.7% | 100.1% | **none**, English lowercased | 4.33 GB |

Both were deterministic (identical text on all three runs) and neither repeated itself (no 8-token window occurs
twice). **The accuracy tie is the expected result on clean synthetic speech** and says nothing about FireRed's claimed
advantage on accents, dialects or noise, which this clip does not contain. On this test it buys nothing and costs 4.8×
the time plus all punctuation. FireRedASR2 stays on disk (`ttl_seconds: 900`) for dialect audio; it is not the default.

**Harness trap found on the way:** a WAV uploaded with an `.mp3` filename comes back as **HTTP 200 with empty text,
from both models** — omlx names its temp file from the upload's filename and the decoder trusts the extension.

## 3. Image

1024×1024, one discarded warm-up (which loads the model), then 3 timed images (seeds 1–3) of an English photographic
prompt and 1 of a Chinese poster prompt with text to render (「清风茶舍」 / 「每日营业 早九点至晚十点」).

| Model | Runtime | Steps | Per image (median) | Resident | Chinese text |
|---|---|---:|---:|---:|---|
| FLUX.2-klein-4B (Q4_0 GGUF + Qwen3-4B Q4_K_M encoder) | sd.cpp `8caa3f9` | 4 | 76.3 s (sampling 61.4 + VAE 14.0) | ~6.1 GB params | garbled |
| FLUX.2-klein-4B (`Runpod/FLUX.2-klein-4B-mflux-4bit`) | mlx-serve | 4 | **40.5 s** | 4.29 GB | garbled |
| **Qwen-Image-2.1-Turbo** (`ddalcu/…-Turbo-MLX-Serve-4bit`) | mlx-serve | 8 (from the checkpoint) | **118.8 s** (denoise 114.7 + VAE 3.6) | 15.81 GB | **exact, both lines** |
| Qwen-Image-2.1 (`mlx-community/…-MLX-4bit`) | mlx-serve | 40 default | ~576 s projected (14.3 s/step, measured at 2 and 10 steps) | 15.76 GB | not run |

- **Same model, two runtimes: mlx-serve is 1.9× faster than sd.cpp** for FLUX.2-klein-4B, and lighter. The two use
  different quantizations (mflux 4-bit vs GGUF Q4_0 with a Q4_K_M encoder), so this is a runtime-plus-format result.
- **Only Qwen-Image renders Chinese.** Both FLUX runs drew plausible-looking but wrong characters. For posters,
  covers or anything with text, Qwen-Image-2.1-Turbo is the only option here.
- **Use Turbo, not the base.** Same 7B DiT and the same 14.3 s per step; Turbo needs 8 steps where the base wants 40.
  The 10-step base sample was already usable, but nothing was gained by waiting 5× longer.
- **Packs are runtime-specific.** `OsaurusAI/Qwen-Image-2.1-Turbo-mflux-4bit` (mflux naming) refuses to load in
  mlx-serve (`MISSING WEIGHT: modulation.0.weight`); use the `ddalcu/…-MLX-Serve-*` packs. Deleted.
- **Memory**: Qwen-Image needs ~15.8 GB, which is why mlx-serve's budget is 17 GB and omlx's was cut from 12 to 10 GB
  (both share the 27 GB wired limit).

## 4. Music (mlx-serve, `/v1/audio/music-generations`)

`ddalcu/ACE-Step-1.5-XL-Turbo-MLX-Serve-8bit`, 8 diffusion steps, 48 kHz stereo WAV. 10 s warm-up (6.4 s, includes load).

| Clip | Wall | Real-time factor | Stages |
|---|---:|---:|---|
| 60 s instrumental (lo-fi hip hop) | 17.6 s | **3.41×** | conditioning 0.15 s, diffusion 15.1 s, VAE 2.4 s |
| 60 s song, Chinese lyrics (verse + chorus) | 17.7 s | **3.39×** | same |

Resident 6.55 GB. A Qwen3-ASR pass over the song recovered most of the lyrics verbatim; one of eight lines
(「蒸笼的白气慢慢上升」) was missing and a few words differed. Musical quality is for the ear:
`artifacts/music-ab-20261206/`.

## 5. Video — not feasible on this machine

| Candidate | Result |
|---|---|
| **LTX-2.5** (`ddalcu/LTX-2.5-MLX-Serve-4bit`, 32 GB on disk, mlx-serve) | **Refused before loading**: needs ~25.55 GB resident (staged), and the preflight wants ~29.7 GB free; 24.9 GB was free **with omlx stopped**. Forcing it with `--skip-mem-preflight` was not tried: on a 32 GB machine that means heavy swap or a hang. The M5 has the same 32 GB, so it will not fit there either. |
| **Wan2.2 TI2V-5B** (`Anes1032/Wan2.2-TI2V-5B-mlx-q8`, 19.6 GB, mlx-video) | **Runs, far too slowly.** 832×480 × 121 frames (5 s at 24 fps), a 4-step probe: T5 encode 38.6 s, **91.8 s per denoise step** (CFG, two forwards), VAE decode 283.9 s, 694 s total. At the default 40 steps: **~67 min per 5 s clip**. Peak memory footprint **37.5 GB** on a 32 GB machine; swap grew from ~3 GB to 10.7 GB used. |

Both packs were deleted. The one plausible way to do video locally is a few-step distillation:
`lBroth/FastWan2.2-TI2V-5B-MLX` (DMD, 3 steps, no CFG; 24.2 GB) would cut the denoise to roughly 3 × 46 s, but it needs
a fork of mlx-video (upstream has no DMD sampler) and the VAE decode alone already swaps at this size — **untested**.

## 6. Search (omlx, `/v1/embeddings` + `/v1/rerank`)

**Question**: is Qwen3-Embedding-4B the right default, does the 8B earn its extra 1.9 GB, and should a reranker sit
behind it? Retrieval is exact cosine top-100 over the whole corpus. A reranker reorders the **top 20** of an embedding
ranking, one `/v1/rerank` request per query.

| Set | Queries | Corpus | Notes |
|---|---|---|---|
| **DuRetrieval** (C-MTEB, Chinese web search) | 100 | 1,500 passages: all 505 labelled positives + **800 BM25 hard negatives** (top 8 unlabelled hits per query, character-bigram BM25 over the full 100k corpus) + 195 random | Built first with random distractors only: the 4B scored nDCG@10 **99.4**, saturated. Hard negatives bring it to 97.0, still near the ceiling |
| **SciFact** (BEIR, English scientific claims → evidence) | 100 | 1,000 abstracts: positives + random | The set that separates the arms |

Passages are cut to 800 characters. "Instruction" arms prefix the **queries only**, in Qwen3's format
(`Instruct: <task>\nQuery: <q>`); documents are always embedded raw. One passage per request
([batching is slower on omlx](../performance.md#generation-workloads-on-the-m2-pro)). Confidence intervals are a
paired bootstrap over the 100 queries (10,000 resamples). The rerank pool is not the limit: the 4B's top 20 already
holds 99.1% of DuRetrieval's positives and 96.0% of SciFact's.

### Embeddings

| Arm | DuRetrieval nDCG@10 | SciFact nDCG@10 | SciFact R@10 / MRR@10 | Index speed (zh / en) |
|---|---:|---:|---:|---:|
| **Qwen3-Embedding-4B** | 97.0 | 81.1 | 93.0 / 77.2 | 2.1 / 2.4 docs/s |
| **4B + query instruction** | 96.9 | **84.7** | 94.0 / 81.6 | same — queries only |
| Qwen3-Embedding-8B | 97.2 | 83.3 | 95.0 / 79.9 | 1.2 / 1.3 docs/s |
| 8B + query instruction | 97.2 | 84.2 | 94.0 / 81.1 | same |

- **The query instruction is the one real gain**: +3.6 on SciFact, 95% CI [+0.9, +6.5]; on Chinese −0.1 [−0.9, +0.7].
- **The 8B buys nothing measurable**: SciFact +2.2 [−1.8, +6.4] raw and −0.5 [−3.0, +2.1] with the instruction;
  Chinese +0.2 and +0.4, both intervals across zero. It indexes 1.8× slower and stores 4096- instead of 2560-dim vectors.

### Rerankers

Reordering the 4B's top 20 (baseline 97.0 / 81.1):

| Reranker (omlx path) | Disk | DuRetrieval nDCG@10 | SciFact nDCG@10 | s / query (zh / en) |
|---|---:|---:|---:|---:|
| Qwen3-Reranker-0.6B 4-bit (causal-LM yes/no) | 0.33 GB | 91.4 (−5.6) | 82.1 (+1.0) | 1.74 / 1.60 |
| bge-reranker-v2-m3 (XLM-R cross-encoder) | 2.1 GB | 95.7 (−1.3) | 79.8 (−1.3) | 1.53 / 0.77 |
| jina-reranker-v3.5 (listwise, CC-BY-NC) | 1.1 GB | 95.3 (−1.7) | 83.0 (+1.9) | 1.31 / 1.20 |
| Qwen3-Reranker-4B 4-bit (causal-LM yes/no) | 2.1 GB | 96.0 (−1.0) | 84.3 (+3.2) | **10.25 / 9.44** |

Every reranker loses on Chinese, and none reaches what the free query instruction gives on English (84.7). The fair
test therefore puts a reranker on the **best base** (4B + query instruction, 96.9 / 84.7) and passes it the task
instruction through `/v1/rerank`'s `instruction` field. For the Qwen3 rerankers DuRetrieval's instruction *is* omlx's
built-in default, so only SciFact was re-run:

| Reranker on the best base, with instruction | DuRetrieval nDCG@10 | SciFact nDCG@10 (Δ vs 84.7, 95% CI) |
|---|---:|---:|
| jina-reranker-v3.5 | 95.0 (−1.9) | 82.4 (−2.3) |
| Qwen3-Reranker-0.6B | — | 81.4 (−3.3, [−7.4, +0.6]) |
| Qwen3-Reranker-4B | — | **86.2** (+1.5, [−2.2, +5.5]) at 9.53 s/query |

**Qwen3-Reranker-4B does not fit omlx's 10 GB budget at this pool size.** omlx scores all 20 candidates in one batch,
and the activations pushed it past the hard-pressure threshold (95% of 10 GB): the enforcer **evicted it four times
in 26 minutes** mid-run (once more in the 23-minute instruction run), and it was reloaded on the next request. Its 9–10 s per query includes that thrashing — the
real cost on this box, not a measurement artefact.

**Verdict**: **no reranker on this box.** Index with Qwen3-Embedding-4B and send queries with the instruction prefix;
leave documents raw. The best reranker setup measured — Qwen3-Reranker-4B, best base, task instruction — adds
+1.5 nDCG@10 on English that the bootstrap cannot separate from zero, costs ~9.5 s per query and thrashes omlx's
memory budget, and every reranker lowered the Chinese score. The small and mid-size rerankers (0.6B, bge, jina) are
worse than no reranker on the best base.

Changes made from this: bge-reranker-v2-m3, jina-reranker-v3.5-mlx and Qwen3-Reranker-4B (all downloaded for this
eval) were deleted, and their `ttl_seconds` entries removed from `~/.omlx/model_settings.json` (backup
`.bak-20261206-pre-reranker-cleanup`). Qwen3-Reranker-0.6B and Qwen3-Embedding-8B predate the eval and stay on disk;
neither earned a place in a pipeline. The homelab LiteLLM routes only the 4B embedding, so no consumer changes.

## Caveats

- **One candidate per slot**, chosen from earlier research; not a market survey.
- **Synthetic audio**: both the TTS round-trip and the ASR clip are clean TTS output. They catch truncation, collapse
  and gross intelligibility failures — the production failure modes — not accent or noise robustness.
- **Image and music quality are not scored**, apart from the Chinese-text check, which is pass/fail by eye. Samples
  are kept for that reason.
- No run was repeated on another day or a different memory state.
- **Search sets are small**: 100 queries each, over 1,000–1,500 passages rather than the full corpora, so absolute
  scores are higher than a real index would give. Read differences through the bootstrap intervals; most gaps under
  ~3 nDCG points are noise. DuRetrieval's labels are known to be incomplete, so some BM25 hard negatives may be
  unlabelled relevant passages — a reranker that surfaces them is scored down for it. SciFact has no such issue and
  tells the same story.

## Reproduce

Harness scripts lived in the session scratchpad and are not committed; the shapes are above.

```bash
make detect-machine; pmset -g batt; pmset -g | grep lowpowermode
make omlx-start                                    # TTS / ASR / embeddings / rerank on :8000
make mlxserve-install && make mlxserve-start       # image / music on :11234
make mlxserve-pull MLXS_REPO=ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit
make mlxserve-pull MLXS_REPO=Runpod/FLUX.2-klein-4B-mflux-4bit
make mlxserve-pull MLXS_REPO=ddalcu/ACE-Step-1.5-XL-Turbo-MLX-Serve-8bit
curl -s localhost:11234/v1/images/generations -H 'Content-Type: application/json' \
  -d '{"model":"ddalcu/Qwen-Image-2.1-Turbo-MLX-Serve-4bit","prompt":"…","size":"1024x1024","seed":1}'
```

Search data: DuRetrieval from `C-MTEB/DuRetrieval` (corpus, queries) + `C-MTEB/DuRetrieval-qrels` (dev), SciFact from
`mteb/scifact` (corpus, queries, test qrels), both via Hugging Face's `refs/convert/parquet` branch. Query sample and distractors are
seeded (`20261206`). Rerank requests are Cohere-shaped:
`{"model", "query", "documents": [...], "return_documents": false, "instruction": "<task>"}` → `results[].relevance_score`.
