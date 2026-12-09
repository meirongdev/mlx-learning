# ltx-2-mlx — LTX-2.5 text/image-to-video (dgrauet/ltx-2-mlx, MIT; weights: LTX-2.x Community License).
#
# A CLI, not a server: no port, no OpenAI endpoint. It is the one video path that fits a 32 GB Mac,
# because `--low-ram` streams the 22B transformer from SSD block by block instead of holding it
# resident (mlx-serve's LTX pack needs ~25.6 GB resident and is refused here).
#
# Memory: a run peaks around 15 GB of Metal memory on its own, outside omlx's 10 GB and mlx-serve's
# 17 GB budgets. Run it while mlx-serve has no model resident (it evicts after 900 s idle), or stop it.
#
# Weights live in models-ltx/, not models/: omlx scans models/ and would try to classify the pack.
# Both repos are gated (auto-approved): accept the licence on each model page once, and use a token that
# may read gated repos. An HF_TOKEN in the environment overrides `hf auth login` (stale one: 401).

.PHONY: ltx-install ltx-model-download ltx-info ltx-generate

LTX_DIR        ?= vendor/ltx-2-mlx
LTX_REF        ?= fb838fb
LTX_BIN        ?= $(LTX_DIR)/.venv/bin/ltx-2-mlx
LTX_PYTHON     ?= $(LTX_DIR)/.venv/bin/python
LTX_PACK       ?= dgrauet/ltx-2.5-mlx-q8
LTX_MODEL_DIR  ?= models-ltx/$(subst /,__,$(LTX_PACK))
LTX_LORA_REPO  ?= Lightricks/LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler
LTX_LORA       ?= models-ltx/$(subst /,__,$(LTX_LORA_REPO))/ltx-2.5-22b-ic-lora-pixel-spatial-upscaler-x2-1.0.safetensors
LTX_OUT_DIR    ?= artifacts/ltx
PROMPT         ?= a red fox trotting through a misty pine forest at dawn, soft light, cinematic
LTX_WIDTH      ?= 768
LTX_HEIGHT     ?= 512
LTX_FRAMES     ?= 49
LTX_FPS        ?= 24
LTX_SEED       ?= 42
# --dfr: distilled stage 1 + detailing IC-LoRA stage 2 (the author's M2 Pro reference mode).
# 2.2x faster, slightly less detail: LTX2_COMPUTE_DTYPE=float16 make ltx-generate LTX_MODE_ARGS=--distilled
LTX_MODE_ARGS  ?= --dfr --detailing-lora $(LTX_LORA)

##@ ltx-2-mlx (LTX-2.5 text/image-to-video CLI)

ltx-install: ## Clone ltx-2-mlx at LTX_REF into vendor/ and install its runtime with uv
	@if [ ! -d "$(LTX_DIR)/.git" ]; then git clone https://github.com/dgrauet/ltx-2-mlx.git "$(LTX_DIR)"; fi
	@git -C "$(LTX_DIR)" fetch --quiet origin && git -C "$(LTX_DIR)" checkout --quiet "$(LTX_REF)"
	@cd "$(LTX_DIR)" && uv sync
	@echo "ltx-2-mlx $$(git -C "$(LTX_DIR)" log -1 --format='%h %cs') installed: $(LTX_BIN)"

ltx-model-download: ## Download LTX_PACK (~75 GB for q8) + the detailing IC-LoRA into models-ltx/ (needs a valid HF_TOKEN)
	@test -x "$(LTX_PYTHON)" || { echo "ltx-2-mlx not installed. Run: make ltx-install"; exit 1; }
	@HF_TOKEN="$(HF_TOKEN)" $(LTX_PYTHON) -c '\
import os; from huggingface_hub import snapshot_download; \
token = os.environ.get("HF_TOKEN") or None; \
jobs = [("$(LTX_PACK)", "$(LTX_MODEL_DIR)"), ("$(LTX_LORA_REPO)", "$(dir $(LTX_LORA))")]; \
[(print(f"{r} -> {d}", flush=True), snapshot_download(repo_id=r, local_dir=d, token=token, max_workers=8)) for r, d in jobs]' \
	|| { echo "Download failed. A 401 means HF_TOKEN is missing or invalid, or a licence is not accepted on:"; \
	     echo "  https://huggingface.co/$(LTX_PACK)"; echo "  https://huggingface.co/$(LTX_LORA_REPO)"; exit 1; }

ltx-info: ## Show model info and ltx-2-mlx's memory estimate for LTX_MODEL_DIR
	@$(LTX_BIN) info --model "$(LTX_MODEL_DIR)"

ltx-generate: ## Text-to-video: PROMPT="..." [LTX_FRAMES=49 LTX_WIDTH=768 LTX_HEIGHT=512] -> artifacts/ltx/
	@test -x "$(LTX_BIN)" || { echo "ltx-2-mlx not installed. Run: make ltx-install"; exit 1; }
	@test -d "$(LTX_MODEL_DIR)" || { echo "No weights in $(LTX_MODEL_DIR). Run: make ltx-model-download"; exit 1; }
	@mkdir -p "$(LTX_OUT_DIR)"
	@out="$(LTX_OUT_DIR)/ltx-$$(date +%Y%m%d-%H%M%S).mp4"; \
	/usr/bin/time -l $(LTX_BIN) generate $(LTX_MODE_ARGS) --model "$(LTX_MODEL_DIR)" \
		-p "$(PROMPT)" -W $(LTX_WIDTH) -H $(LTX_HEIGHT) -f $(LTX_FRAMES) --frame-rate $(LTX_FPS) \
		--seed $(LTX_SEED) --low-ram -o "$$out" && echo "Wrote $$out"
