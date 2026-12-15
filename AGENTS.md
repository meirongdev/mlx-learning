# AGENTS.md

Single source of truth for AI assistants and contributors.
`CLAUDE.md`, `QWEN.md`, and `.github/copilot-instructions.md` are symlinks to
this file — edit here only.

This file holds **only the rules and traps** — what must be loaded before you
touch anything. Everything else (numbers, catalog, configs, commands, layout)
lives in `docs/` and `README.md`, to be read on demand.

| Need | Read |
|------|------|
| Model slugs, naming, per-endpoint requirements | [docs/models.md](./docs/models.md) |
| What's on disk and what was rejected, **per machine** | [M2 Pro](./docs/models-m2pro.md) · [M5](./docs/models-m5.md) · [M5 Max](./docs/models-m5max.md) |
| Benchmark numbers, break-even tables, quantization findings, what's been tried | [docs/performance.md](./docs/performance.md) |
| Server setup, omlx config, MTP mechanics, memory tuning, metrics/Prometheus, assistant configs | [docs/serving.md](./docs/serving.md) |
| Per-run benchmark reports, and how to run one | [docs/benchmarks/](./docs/benchmarks/) |
| Commands, layout, onboarding | [README.md](./README.md) and `make help` |

When they disagree, **this file's rules and the `docs/` numbers win.** `README.md`'s
headline figures are derived from `docs/performance.md` — move a number there and
update the README in the same commit, or the two start contradicting each other.

## The machines

Two 32 GB boxes with different memory subsystems **and different jobs**. The
Makefile's `MODEL_REPO` is set only on the M5 (→ Inkling 2 Mini); everywhere else
it is empty and the model targets refuse to run without an explicit one.

| Machine        | Bandwidth  | Role |
| -------------- | ---------- | ---- |
| M2 Pro MacBook | 200 GB/s   | **Generation-only since 2026-12-06** — no chat LLM on disk. omlx serves ASR, TTS and embeddings (no reranker: none helped), **one model per type** (the user's rule, 2026-12-12 — a better model replaces the incumbent, never joins it; the one exception is TTS, which keeps both Qwen3-TTS and Ming-3.0-tts); image and music generation run on their own stacks. Image → SVG is the Unlimited-SVG CLI, its weights in `models-svg/` because omlx scans `models/` and would serve it at the wrong image size. Video runs through the ltx-2-mlx CLI (`--low-ram` streams LTX-2.5 from SSD, ~15 GB peak), served over HTTP by **ltx-serve** (`:11235`) — resident video models do not fit 32 GB. Chat models live on other machines |
| M5 MacBook Pro | 153.6 GB/s | Chat/VLM via omlx: `mlx-community/Inkling-2-Mini-oQ4e-mtp` (Looped MoE VLM) |

Decode is memory-bandwidth bound, so **the older M2 Pro is faster** for plain
decode — a plain-decode statement only, since speculation inverts the ranking.
Prefill and diffusion are compute-bound, and there the M5's neural accelerators
win (~2.4× on prefill) — the reason the M2 Pro stopped serving chat models.

Five server stacks are wired up, and two of them want the same port:

| Stack | Start | Port | Role |
|-------|-------|------|------|
| omlx | `make omlx-start` | `:8000` | **Default.** Chat, VLM, embeddings, rerank, audio |
| vllm-mlx | `make vllm-start` | `:8000` | Alternative engine — **collides with omlx, stop one before starting the other** |
| mlx-serve | `make mlxserve-start` | `:11234` | Image + music generation (M2 Pro). A LaunchAgent the homelab repo manages (`just mlx-serve`); **API key required, loopback included**. **Shares the 27 GB GPU limit with omlx**: omlx capped at 8 GB, mlx-serve at 19 |
| stable-diffusion.cpp | `make sd-start` | `:7860` | Text-to-image (FLUX.2 Klein 4B) — 1.9× slower than mlx-serve; removed from the M2 Pro 2026-12-07 (`make sd-install sd-model-download` restores it) |
| mlx_lm.server | `make server-start` | `:5001` | Legacy, single-model, testing only |

Video is a CLI behind a wrapper, not a server of its own: **ltx-2-mlx** (`make ltx-generate`, M2 Pro), exposed
as OpenAI `/v1/videos` by **ltx-serve** (`make ltxs-start`, port `:11235`, 2026-12-09). Its ~15 GB peak sits outside
both servers' budgets — ltx-serve waits for mlx-serve's idle eviction and refuses rather than over-committing, so
image generation and video are mutually exclusive on this box. The LaunchAgent the homelab gateway calls is managed
from that repo (`cd macbook/ansible && just ltx-serve`); the make targets here are for ad-hoc runs.

## Hard rules

1. **Identify the machine first.** Any download / serve / benchmark step runs
   `make detect-machine` (or `scripts/detect_machine.sh`) first, or its output is
   unattributable. A failed detect leaves `MODEL_REPO` empty (as on the M2 Pro), so
   the model targets stop with an error; before 2026-12-06 they fell back to a Qwen
   repo and silently downloaded 19 GB and benchmarked the wrong model. Pass
   `MODEL_REPO=` explicitly rather than trusting a default.
2. **Speculative decoding is conditional — work out the break-even before
   enabling it, never by reputation.** It ranges from −12% to +98% across the
   machine × model × runtime combinations measured here; parallel decoding
   (DiffusionGemma, −68%) stays rejected everywhere. The governing number is
   `speedup = accepted_tokens_per_round / c`, where `c` is the cost of one verify
   forward in decode-steps. **Measure acceptance from the server's own log —
   never assume it.** Per-machine break-even table:
   [docs/performance.md](./docs/performance.md#speculative-decoding-the-break-even-table).
   How to enable it: [docs/serving.md](./docs/serving.md#enabling-mtp-speculative-decoding).
3. **Drafter attachment is fail-soft.** If it fails you silently measure bare and
   fabricate a "no change" result. Confirm the `VLM MTP enabled ... drafter=` log
   line before believing any speculative number.
4. **Warm up before timing.** After a model swap the first full pass can read
   25–30% low, which fabricates spectacular fake speedups.
5. **`make omlx-restart` after every `brew upgrade omlx`.** The upgrade does not
   restart the running server — it deletes the old Cellar directory while the
   LaunchAgent keeps serving from the now-missing path. Symptoms and the
   freshness check: [docs/serving.md](./docs/serving.md).
6. **Never `pip install` to fix a failing omlx endpoint.** The deps ship inside
   the Homebrew build; a 500 means you're on a stale server, not a missing package.
7. **The live omlx config is `~/.omlx/`, not the Makefile flags.** Editing
   `OMLX_EXTRA_ARGS` changes nothing on these machines. It is **three** files,
   all read at startup only: `settings.json` (server-wide), `model_settings.json`
   (per-model — `is_default`, `is_pinned`, `ttl_seconds`, engine flags) and
   `model_profiles.json` (the `{model}:{api_name}` aliases). **A per-model key
   missing from `settings.json` is not evidence that it is unset** — check
   `model_settings.json` before concluding anything.
   [docs/serving.md](./docs/serving.md)
8. **Never flip `skip_api_key_verification: true` to reach the admin API.** It is
   the obvious-looking way to script `/admin/api/stats`, and it turns the entire
   admin panel — settings edits, cache clears — into an unauthenticated endpoint,
   because omlx listens beyond loopback (the whole tailnet on the M2 Pro) with
   `cors_origins: ["*"]`. Admin metrics
   need `auth.api_key` set plus a session cookie; the auth-free counter source is
   `~/.omlx/stats.json` via `make omlx-metrics`.
   [docs/serving.md](./docs/serving.md#metrics-prometheus)
9. **Quote benchmark numbers with their machine and server version.** Both move
   results more than quantization choice does (omlx 0.4.x → 0.5.4rc1 alone was
   +27% on the M2 Pro). **Set `model_fallback: false` before benchmarking** — it
   is `true` since 2026-08-25, and a fallback response echoes back the model name
   you *asked* for, so a typo'd ID yields real-looking numbers for another model.

## Conventions

- `uv` + Makefile are the canonical workflows; no ad hoc `pip` flows.
- `src/` layout; new CLIs go in `[project.scripts]`, not as top-level scripts.
- New Makefile targets go in the matching `make/*.mk` and carry a `## comment`
  so `make help` picks them up. New stacks get their own `.mk` and a `##@ Section`.
- Model catalogs are **one file per machine** (`docs/models-<machine>.md`). Record what you
  install, reject or measure in your own machine's file only, so the three never conflict on
  merge; `docs/models.md` holds only what is true everywhere.
- Model directory naming `models/<repo-with-/-replaced-by-__>` — preserve it so
  multiple models coexist ([docs/models.md](./docs/models.md#naming)).
- PID/log files and tool artifacts live at repo root and are gitignored.
- Style is enforced, not memorized: `make lint typecheck` (ruff + mypy `strict`,
  both configured in `pyproject.toml`).
- Tests are minimal — the benchmark CLI and serving are uncovered.
- Commits: descriptive, imperative mood (`Add feature X`, `Fix bug Y`).
- PRs: `make test lint typecheck` must pass. If the change affects benchmark
  performance, state the delta, the machine (`make detect-machine`), and the
  server version — a number without all three is not reviewable.
- Write benchmark conclusions up as a dated `.md` in `docs/benchmarks/` and fold
  the headline into `docs/performance.md` — **the one running summary for numbers.**
  `docs/benchmarks/README.md` is an index: add the report's row, put no numbers in it.
  Don't commit raw run logs.

## References

- [Apple M5 上 omlx + Gemma4-26B 性能调优实录](https://meirong.dev/posts/omlx-gemma4-m5-optimization/)
- [omlx GitHub Repository](https://github.com/jundot/omlx)
