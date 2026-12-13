SHELL := /bin/bash
.DEFAULT_GOAL := help

# ─────────────────────────────────────────────────────────────────────────────
# Shared configuration. Per-stack config lives in make/*.mk (included below).
#
# Help text is generated from `## comments` on targets and `##@ Section`
# markers — annotate a new target and it shows up in `make help` automatically.
# ─────────────────────────────────────────────────────────────────────────────

UV           ?= uv
PYTHON       ?= .venv/bin/python
HF_TOKEN     ?=
HF_HUB_CACHE ?= $(HOME)/.cache/huggingface/hub

# Per-machine default chat model. Only the M5 has one: the M2 Pro has been
# generation-only since 2026-12-06 (image/audio/video + ASR/TTS/embeddings, no
# chat LLM on disk). Any other result — the M2 Pro or a failed chip detection —
# leaves MODEL_REPO empty, and the targets that need a model stop with an error
# instead of silently downloading one. Override with `MODEL_REPO=... make <target>`.
# See scripts/detect_machine.sh.
MACHINE_CHIP_SHORT ?= $(shell bash scripts/detect_machine.sh --quiet 2>/dev/null | sed -n "s/^MACHINE_CHIP_SHORT='\(.*\)'/\1/p")
ifeq ($(MACHINE_CHIP_SHORT),M5)
MODEL_REPO ?= mlx-community/Inkling-2-Mini-oQ4e-mtp
endif
MODEL_REPO ?=
MODEL_SLUG ?= $(subst /,__,$(MODEL_REPO))
MODEL_DIR  ?= models/$(MODEL_SLUG)

# First recipe line of every target that needs MODEL_REPO.
REQUIRE_MODEL_REPO = @if [ -z "$(strip $(MODEL_REPO))" ]; then \
	echo "MODEL_REPO is empty: no default chat model on this machine ($(or $(MACHINE_CHIP_SHORT),chip not detected))."; \
	echo "Pass one explicitly, e.g. make $@ MODEL_REPO=org/repo"; exit 1; fi

include make/model.mk    # model download, machine detection, system tuning
include make/omlx.mk     # omlx multi-model server (default) + benchmarking
include make/vllm.mk     # vllm-mlx server (alternative engine)
include make/sd.mk       # stable-diffusion.cpp server (text-to-image)
include make/mlxserve.mk # mlx-serve (image / video / music generation)
include make/ltx.mk      # ltx-2-mlx (LTX-2.5 text/image-to-video CLI)
include make/ltxs.mk     # ltx-serve (the CLI behind an HTTP API: OpenAI /v1/videos, M2 Pro)
include make/mineru.mk   # MinerU mineru-api (PDF -> Markdown for OpenMAIC, M5 Max)
include make/legacy.mk   # mlx_lm.server (legacy, testing only)

.PHONY: help quickstart install server-install test lint format typecheck clean

##@ Setup

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"} \
		/^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5); next } \
		/^[a-zA-Z_0-9-]+:.*?##/ { printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2 }' \
		$(MAKEFILE_LIST)
	@printf '\n\033[1mCurrent configuration\033[0m\n'
	@printf '  %-20s %s\n' \
		'MODEL_REPO'    '$(MODEL_REPO)' \
		'MODEL_DIR'     '$(MODEL_DIR)' \
		'OMLX_PORT'     '$(OMLX_PORT)' \
		'VLLM_PORT'     '$(VLLM_PORT)' \
		'SD_PORT'       '$(SD_PORT)' \
		'MLXS_PORT'     '$(MLXS_PORT)' \
		'MINERU_PORT'   '$(MINERU_PORT)' \
		'PORT (legacy)' '$(PORT)'
	@printf '\n\033[1mExamples\033[0m\n'
	@printf '  %s\n' \
		'make quickstart                                        # fresh Mac -> running omlx' \
		'make bench BENCH_ARGS="--max-tokens 1024 --no-unload"  # pass flags to mlx-bench' \
		'make model-download MODEL_REPO=mlx-community/Qwen3-Embedding-4B-4bit-DWQ' \
		''

quickstart: ## One-click: deps -> download model -> start omlx -> health-check
	$(REQUIRE_MODEL_REPO)
	@MODEL_REPO="$(MODEL_REPO)" MODEL_DIR="$(MODEL_DIR)" \
		HOST="$(HOST)" PORT="$(PORT)" \
		HF_TOKEN="$(HF_TOKEN)" \
		bash scripts/bootstrap.sh

install: ## Install base project dependencies
	$(UV) sync

server-install: ## Install serving/download dependencies (--extra server)
	$(UV) sync --extra server

##@ Development

test: ## Run the test suite
	$(UV) run pytest

lint: ## Lint with ruff
	$(UV) run ruff check .

format: ## Format with ruff
	$(UV) run ruff format .

typecheck: ## Type-check with mypy (strict)
	$(UV) run mypy .

clean: clean-server ## Remove venv, caches, and server PID/log files
	rm -rf .venv .pytest_cache .ruff_cache .mypy_cache
	find . -type d -name "__pycache__" -exec rm -rf {} +
