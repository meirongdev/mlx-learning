# Qwen4-35B-A3B oQ4e-mtp on M5 Max — 2026-12-06

**Host**: Apple M5 Max, **128 GB**, 460 GB/s (`detect_machine.sh`'s table value — the same
conservative figure the bf16 report used), GPU wired limit unset. *A third machine — not in
AGENTS.md's two-machine table.*
**Server**: omlx **0.8.5** (Homebrew, LaunchAgent), `model_fallback: false`.
**Model**: `mlx-community/Qwen4-35B-A3B-oQ4e-mtp` (HF rev `1818a053`), 22 files, 35.22 GB,
mixed 4/6/8-bit, native MTP head (76 `mtp.*` tensors), n-gram table 4-bit gs 32. It is served
as **`Qwen__Qwen4-35B-A3B`**: the directory keeps the name the official bf16 repo had, so the
external model name (and its `model_settings.json` entry) did not change.
**Method**: identical metric to the [bf16 report](./m5max-qwen4-35b-a3b-bf16-20261205.md) —
server-reported `usage.generation_tokens_per_second` (excludes TTFT), greedy, 512 tokens,
non-streaming, one discarded warm-up per prompt, 3 timed runs. **The prompts are not the bf16
report's** (those scripts were never committed), so the cross-build comparison is of magnitude,
not a controlled A/B. Driver: ad-hoc script, not committed (`scripts/mtpbench.py` was not used).

**Why this exists.** The request was to replace the bf16 checkpoint with the official FP8 build
and keep the omlx name. FP8 was ruled out by reading omlx's loader (section 3); the 4-bit
`oQ4e-mtp` was installed instead, and the bf16 build (113.6 GB) deleted.

## Headline

1. **Decode with MTP on: 166.9 tok/s (prose) / 196.0 tok/s (code)** — about **1.98× / 2.20×**
   the bf16 build's MTP-on 84.3 / 88.9 tok/s (2026-12-05, same machine, same omlx version).
   **Partly attributable** (see *Follow-up*): the prompts still differ from the bf16 report's, but
   a same-session MTP-off run gives 137.5 / 136.8 tok/s, so **MTP is worth +20% (prose) / +45%
   (code) at short context**; the rest — 63 → ~137 tok/s bare, ×2.2 — comes from the 4-bit weights
   and the n-gram table now being resident (that split is unmeasured).
2. **It loads fully resident.** Log: `Qwen4-Exp PLE mode … : resident`; the engine pool
   accounts **33.17 GB** (estimate 34.44 GB). The bf16 build needed 66–68 GB and had its n-gram
   table forced to SSD. No `PLE: warm gather` / `forced to SSD` line has appeared since the swap.
3. **MTP is attached and active** (hard rule 3, checked in `~/.omlx/logs/server.log`):
   `Lightning MTP enabled … (checkpoint layout: mtp.)` at load and `MTP path activated` plus a
   `MTP[n] finish=… tok/cycle=… accept=…` line on every request. The literal
   `VLM MTP enabled … drafter=` line of the external-drafter path is not printed for Qwen4's
   own head; these are its equivalents.
4. **The FP8 build was rejected without being run**: omlx 0.8.5 expands its weights to bf16 at
   load, so it buys disk space and little else (section 3). Code reading, not a measurement.
5. **Production setting changed afterwards: `mtp_enabled: false`.** With four concurrent
   long-context streams MTP cost 26% of aggregate throughput, and at ~99k context it gained
   nothing (*Follow-up*). The headline figures above are therefore the MTP-**on** ones.

## Results

3 timed runs per cell after one discarded warm-up; no other request overlapped any timed run
(checked against the log, see Caveats).

| Config | prompt | tok/s (mean) | per-run | TTFT |
|---|---|---:|---|---|
| MTP on | prose | **166.94** | 166.11 / 165.70 / 169.01 | 0.08–0.09 s |
| MTP on | code | **196.03** | 188.73 / 196.65 / 202.72 | 0.07–0.09 s |

All six runs hit `max_tokens` (`finish_reason: length`, 512 tokens). The server's own
per-request line, which includes TTFT, reads 161.3 / 161.8 / 164.5 (prose) and
182.4 / 190.1 / 197.5 (code) — ~3% below the table, as expected.

**MTP, per timed run** (from the `MTP[n] finish=` log lines, never assumed):

| prompt | run | cycles | tokens/cycle | accepted |
|---|---:|---:|---:|---:|
| prose | 1 | 284 | 1.80 | 226/345 (65.5%) |
| prose | 2 | 292 | 1.75 | 218/329 (66.3%) |
| prose | 3 | 263 | 1.95 | 247/377 (65.5%) |
| code | 1 | 256 | 2.00 | 226/256 (88.3%) |
| code | 2 | 226 | 2.27 | 256/317 (80.8%) |
| code | 3 | 198 | 2.59 | 286/365 (78.4%) |

Within the code cell, identical greedy prompts gave 188.7 → 196.7 → 202.7 tok/s as
tokens/cycle rose 2.00 → 2.27 → 2.59 and acceptance fell 88.3% → 78.4% — **seen, not
explained** (n=3). Tokens/cycle, not acceptance %, is what tracks speed here.

**Against the bf16 build** (same machine, omlx 0.8.5, same metric; different prompts):

| Build | MTP | prose | code | Resident | Source |
|---|---|---:|---:|---:|---|
| bf16 (113.6 GB) | off | 62.91 | 63.05 | 66–68 GB, n-gram on SSD | [bf16 report](./m5max-qwen4-35b-a3b-bf16-20261205.md) |
| bf16 (113.6 GB) | on | 84.29 | 88.92 | 66–68 GB, n-gram on SSD | same |
| oQ4e-mtp (35.2 GB) | on | **166.94** | **196.03** | **33.2 GB, all resident** | this report |

The bf16 acceptance was 70–75% (prose) / 77–79% (code) at 2.07–2.55 tokens/cycle. For this
build, `c = tokens/cycle ÷ speedup` ≈ **1.5 (prose) / 1.6 (code)** — *derived*: tokens/cycle
(1.83 / 2.29, mean of the three runs above) over the speedup from the later same-session MTP-off
run (×1.205 / ×1.446); the two were measured about 40 minutes apart.

**Not measured in this first session** (prefill and MTP-off decode were added later — see
*Follow-up*): quality of the mixed 4/6/8-bit build against bf16, vision, long-context quality.
The one functional check — `17*23` → `391`, 11
reasoning tokens — passed twice (after load, and after the bf16 directory was deleted).

**Load**: 4.05 s (`model_load_duration`, first request). The files had just been downloaded, so
page-cache state was uncontrolled; treat it as a best case (bf16 took 21.8 s). That first
request decoded at only 11.1 tok/s — a cold-start figure and the reason hard rule 4 exists.

## Why not the FP8 build

`Qwen/Qwen4-35B-A3B-FP8` (HF rev `4d35041f`) is 60.2 GB in 33 shards: block-wise FP8
(e4m3, 128×128 blocks, `weight_scale_inv`, dynamic activations), the MTP head kept
(1,565 `mtp.*` tensors). MLX has no native FP8 matmul, and omlx 0.8.5 handles it in
`Model.sanitize` (`omlx/patches/mlx_vlm_qwen4_exp_compat/vendor/mlx_vlm/models/qwen4_exp/qwen4_exp.py`),
which calls `dequantize_fp8_weights` (`omlx/patches/mlx_vlm_mtp/qwen38_fp8.py`): every FP8
tensor is expanded to **bf16** with `mx.eval` at load. Consequences, all from the code:

- **Resident backbone is bf16-sized**, i.e. the same as the bf16 build; decode reads bf16 weights, so
  **no decode gain**, and the load does extra work (31,488 scale grids to apply).
- **Only disk shrinks** (113.6 → 60.2 GB). The one exception is the n-gram table, which stays FP8
  and is decoded per gathered row (`language.py`: `ShardedEmbedding` and the `F8_E4M3` branch of
  `to_mx`) — so it *might* have fit resident
  where bf16 could not. That was **not tested**: the download was stopped at ~17 GB when the
  4-bit build was chosen.

## Which 4-bit build

Sizes and MTP tensors read from the HF API / safetensors index on 2026-12-06.

| Repo | Size | MTP head | Measured here |
|---|---:|---|---|
| `mlx-community/Qwen4-35B-A3B-4bit` | 32.2 GB | none | M5 (32 GB): 50.75 tok/s, no drafter — [M5 report](./m5-qwen4-35b-a3b-20261205.md) |
| `unsloth/Qwen4-35B-A3B-MLX-4bit` | 34.9 GB | none | no |
| **`mlx-community/Qwen4-35B-A3B-oQ4e-mtp`** | 35.2 GB | 76 tensors | **this report**; M5 (32 GB): 45.33 / 46.68 tok/s with MTP — *slower* than the plain 4bit |
| `RadixArk/Qwen4-35B-A3B-NVFP4` | 46.9 GB | 31 tensors | no |

The 32 GB M5 result and this one disagree about whether `oQ4e-mtp` is worth it, and they are
not in conflict: there the build was squeezed against the memory ceiling with its n-gram table on
SSD; here it is resident with 80+ GB to spare. **The plain 4bit was not run on the M5 Max**, so
`oQ4e-mtp` is not shown to be the best 4-bit build on this machine, only a fast one. The M5
report's unexplained finding (bare oQ4e 30% slower than the plain 4bit on ~6% more backbone
bytes) was not revisited.

## Swap procedure and traps

1. Download to a staging directory **outside** omlx's `model_dir` (`~/.omlx/staging/…`), so omlx
   never sees a half-downloaded model and the old build stays serving until the swap.
   22/22 files were checked against the HF API sizes.
2. **Re-apply the tokenizer patch.** The repo's `tokenization_qwen4.py` is byte-identical to
   upstream, and transformers' static dependency scan demands `xgrammar` because line 121
   imports it lazily inside `init_xgrammar()` (an SGLang-only hook). The same one-line local patch
   as in the bf16 report (wrap `from xgrammar import TokenizerInfo` in `try/except ImportError`)
   was copied over. **A re-run of `make model-download` / `snapshot_download` overwrites it** and the
   load then fails. (Never `pip install xgrammar` — hard rule 6.)
3. `make omlx-stop` → rename the old directory away → move the new one into
   `~/.omlx/models/Qwen__Qwen4-35B-A3B` → `make omlx-start`. `model_settings.json` was **not** edited:
   `mtp_enabled`, the sampling defaults and `trust_remote_code: true` are keyed on the directory
   name and carried over. Model discovery is at startup only.
4. `qwen4_ple_ssd_offload` is **not** set for this entry and does not need to be: omlx forces it on
   only when a resident load would leave no room to serve prompts under the memory ceiling
   (`engine_pool.py`, the `Qwen4-Exp PLE forced to SSD … leaves no room` branch, which also warns of
   "roughly 2.5x slower" decode). On the 32 GB M5 it must be set by hand; here it is chosen
   automatically and the log says `resident`.
5. The bf16 directory (113.6 GB) was kept in staging until the new build answered correctly,
   then deleted at the user's request.
6. **Trap I missed: the KV prefix cache survives a same-name swap.** omlx keys cache blocks by a
   hash that includes the model *name* (`paged_cache.py`: `hasher.update(model_name…)`), and each
   block's metadata carries `model_name` and a layer-structure signature but **no weight
   fingerprint** — so bf16-written blocks and oQ4e-written blocks are indistinguishable. Evidence it
   happened: the server was idle from 18:23:56 to 18:24:30 and the new build had stored only 24-token
   blocks, yet the first agent request at 18:24:32 restored **113,940 cached tokens** (56 blocks,
   2.46 GB) from SSD — a prefix only the bf16 build can have written. So the new build has been
   attending to bf16-computed K/V and GDN state for those prefixes. **The effect on output quality is
   unmeasured** (same architecture, quantised weights — probably small, but it is not defined
   behaviour). **Done afterwards** (see *Follow-up*): omlx was stopped and every Qwen4 cache file
   deleted. Do this whenever a model is swapped under the same name. My benchmark runs are essentially unaffected: their
   prompts had only the 26-token template prefix cached.

## Caveats

- **Smoke-level**: one prompt per cell, greedy, n=3, one server version, one session.
- **Two external clients share this server.** (1) A pair of 16-token requests about every 31 s
  (the bf16 report saw the same pattern, addressed to `Qwen3.8-27B-MLX-4bit`; here the log shows
  the pair addressed to `Qwen__Qwen4-35B-A3B`, reason not investigated). One pair overlapped the
  first, discarded warm-up; the next started ~0.15 s after the last timed run ended.
  (2) From about 18:24 an **agent-style client** (prompts 1.1k–157k tokens,
  `finish_reason=tool_calls`, `max_tokens=32000`, ~93% prefix-cache hits) keeps **4–7 requests
  active continuously** — a 27-sample, 1 Hz poll of `GET /api/status` never saw the server idle.
  **The decode runs are clean**: against the complete log (a long request is logged only when it
  finishes), 0 of the 8 decode requests overlapped any agent request; the first one ended at
  18:24:40, after the decode window (18:23:26–18:23:55). **A prefill run made at ~18:39 was
  fully contaminated** — all 20 requests overlapped 2–3 agent requests — and is **discarded** (clean
  prefill figures were measured later with the service offline — see *Follow-up*). The first overlap filter excluded only the 16-token pairs and
  missed this.
- **Pool accounting**: after the restart only this model is loaded (pool total 34.44 GB);
  `Qwen3.8-27B-MLX-4bit` is installed but was not resident during the measurement. If a second
  large model is loaded, the available memory shrinks and omlx may choose the SSD mode for the
  n-gram table again — untested.
- Numbers are for this machine and omlx 0.8.5 only; they are not comparable with the M2 Pro / M5
  tables in `performance.md` (different machine, model family, precision, metric).

## Follow-up — clean measurements with the service offline (2026-12-06, 18:56–19:07)

Same machine, omlx 0.8.5. The agent client kept the server busy (4–7 active requests, never idle),
so omlx was **stopped at 18:56:02 and restarted at 19:07:15** (external clients were refused for
11 minutes) and everything below ran on a **private loopback instance** (`omlx serve --host
127.0.0.1 --port 8099`) that no other client could reach. Driver: ad-hoc scripts, not committed.
Prompts are synthetic random-word text, so MTP acceptance is not representative of real agent text.

**Cache cleanup first.** Every Qwen4 cache file was deleted with omlx stopped: 2,549 KV blocks
(108.6 GB), 2,558 GDN sidecars (165.1 GB) and 284 vision features (1.3 GB) — 275 GB, disk free
274 → 530 GiB. The pre-check classified before deleting: all KV blocks carried `model_name`
`Qwen__Qwen4-35B-A3B`, all sidecars were 40-layer (Qwen4's), and the vision cache held **one
Qwen3.8 entry**, so the check failed and the scope was narrowed — that entry and the 40
`response-state` JSON files were kept.

**Trap: `omlx serve --host/--port` rewrites `~/.omlx/settings.json`** (`host`, `port`; it also dropped
`qwen4_gdn_decode_wide_proj` and added default keys). Left alone, the brew service would have
restarted bound to `127.0.0.1:8099`. Each test config was rebuilt from a backup
(`~/.omlx/backup-20261206/`) and the final config is that backup plus one model setting
(verified JSON-equal apart from `mtp_enabled`).

**Prefill, cold (no cache hit, single stream, one warm-up discarded):**

| Prompt tokens | tok/s | TTFT |
|---:|---:|---:|
| ~4.0k (×3) | 4,595 / 4,694 / 4,714 | 0.85–0.86 s |
| ~16k (×2) | 4,840 / 4,703 | 3.30 / 3.38 s |
| 63.3k | 4,467 | 14.17 s |
| 111.0k | 3,926 | 28.27 s |

**Decode and cache restore** (greedy; the ~99k prompt is cached after its first run):

| | MTP on | MTP off |
|---|---:|---:|
| short prompt, prose / code | 165.7 / 197.8 | 137.5 / 136.8 |
| ~99k context, single stream (4 runs) | 111.5 / 115.9 / 101.2 / 119.1 | 113.1 / 112.5 / 112.9 / 113.2 |
| TTFT, cached ~99k prefix restored from SSD | 1.13 s first read, then 0.36 / 0.34 s | 0.34–0.36 s |

**Four concurrent agent-like streams** (each ~99k cached + ~2.5k new tokens, 256 output, 3 rounds,
all prefixes pre-warmed). The real agent load measured earlier — per-request decode median 35.6 tok/s,
~61 tok/s aggregate, TTFT median 2.5 s — is the same order, so the speed seen in production is what
this hardware gives at that concurrency, not a fault.

| Config | Aggregate tok/s, rounds 1 / 2 / 3 | Per-request decode (mean) | TTFT median / max |
|---|---|---:|---|
| MTP on (baseline) | 63.7 / 79.6 / 77.9 | 30.5 | 4.6 s / 8.2 s |
| **MTP off** | **95.9 / 98.7 / 102.9** | **42.8** | **3.8 s / 5.5 s** |
| MTP on + 16 GB RAM hot cache (write-through) | 65.3 / 79.8 / 83.7 | 29.9 | 4.1 s / 6.2 s |
| MTP on + chunked prefill | 71.3 / 91.7 / 88.8 | 34.8 | 4.0 s / 5.1 s |

**Decision: `mtp_enabled: false` in production** (only that setting changed). MTP off beat MTP on in
every concurrent round (aggregate +35% on the means, +40% per request, TTFT no worse) and ties it at
~99k context; MTP on wins only for short-prompt single-stream decode (+20% prose, +45% code), which is
not what this server mostly serves — observed traffic was long-context agent requests, 2–7 at a time.
The cost is that short chat prompts decode at ~137 instead of ~166–198 tok/s. Revert by setting
`mtp_enabled: true` in `model_settings.json` and restarting.

- **Hot cache: enabled but no effect.** The log confirms `hot_cache=16.00 GB`; restore TTFT was
  0.33 s against 0.34 s, and the aggregate matched the baseline. The log labels every restore
  `source=paged`, so it cannot show which tier served it; the likely reason is that the OS page cache
  already serves repeat SSD reads at memory speed. Not adopted.
- **Chunked prefill: +14% on the means, inside the round-to-round spread** (the baseline alone
  ranged 63.7–79.6), and not tested together with MTP off. Not adopted.

Limits: three rounds per cell, one server session per config, 4-way concurrency against a real
median of about 2, synthetic prompts, and the MTP-on/off figures at 2-way concurrency were not measured.

## Open items

The plain `Qwen4-35B-A3B-4bit` on this machine; MTP on/off at **2-way** concurrency (the real
median); chunked prefill combined with MTP off; a quality eval of the mixed 4/6/8-bit build against
bf16 and of the effect of the same-name cache reuse before the cleanup (the bf16 files are gone —
re-download 113.6 GB); vision checks; the NVFP4 build.
