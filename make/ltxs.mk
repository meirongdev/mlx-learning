# ltx-serve — LTX-2.5 text-to-video over HTTP (OpenAI /v1/videos shape) on the M2 Pro.
#
# ltx-2-mlx is a CLI (make/ltx.mk) and mlx-serve refuses its packs (~25.6 GB resident). This wraps
# the CLI in the three endpoints LiteLLM's /v1/videos already speaks, so the gateway can route a
# video alias at this box: POST /v1/videos -> id, GET /v1/videos/<id> -> status,
# GET /v1/videos/<id>/content -> mp4.
#
# The service the gateway talks to is a LaunchAgent managed from the homelab repo
# (`cd macbook/ansible && just ltx-serve`). The targets below are for ad-hoc runs and testing;
# they refuse to start when the port is already held, so they never fight it.
#
# Memory: one job at a time, ~15 GB peak Metal — outside omlx's 10 GB and mlx-serve's 17 GB.
# The service waits for mlx-serve's idle eviction before a run and refuses rather than
# over-committing. Measured: 49 frames ~216 s, 137 frames ~618 s (docs/benchmarks/).
#
# Network: loopback only; tailnet peers reach it through a Tailscale Serve TCP forward
# (`make ltxs-tailnet`), which the LAN cannot use. Never bind 0.0.0.0. The service asks for an
# API key even on loopback, because a forwarded connection looks local to it.

.PHONY: ltxs-start ltxs-stop ltxs-status ltxs-tailnet ltxs-tailnet-off

LTXS_PORT          ?= 11235
LTXS_PID           ?= ltx-serve.pid
LTXS_LOG           ?= ltx-serve.log
LTXS_MODEL_DIR     ?= models-ltx/dgrauet__ltx-2.5-mlx-q8
LTXS_LORA          ?= models-ltx/Lightricks__LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler/ltx-2.5-22b-ic-lora-pixel-spatial-upscaler-x2-1.0.safetensors
LTXS_KEY_FILE      ?= $(HOME)/.ltx-serve/api-key
LTXS_MODEL_LABEL   ?= ltx-2.5-22b-q8
LTXS_EXTRA_ARGS    ?=

##@ ltx-serve (LTX-2.5 video over HTTP, port 11235)

ltxs-start: ## Start ltx-serve ad-hoc on 127.0.0.1:LTXS_PORT (the LaunchAgent is the real service)
	@test -s "$(LTXS_KEY_FILE)" || { echo "No API key at $(LTXS_KEY_FILE): the service refuses to run without one."; exit 1; }
	@test -x vendor/ltx-2-mlx/.venv/bin/ltx-2-mlx || { echo "ltx-2-mlx not installed. Run: make ltx-install"; exit 1; }
	@test -d "$(LTXS_MODEL_DIR)" || { echo "No weights in $(LTXS_MODEL_DIR). Run: make ltx-model-download"; exit 1; }
	@lsof -nP -iTCP:$(LTXS_PORT) -sTCP:LISTEN >/dev/null 2>&1 && { echo "Port $(LTXS_PORT) already in use:"; lsof -nP -iTCP:$(LTXS_PORT) -sTCP:LISTEN; exit 1; }
	@nohup .venv/bin/python src/mlx_learning/ltx_serve.py --port $(LTXS_PORT) --repo . \
		--api-key-file "$(LTXS_KEY_FILE)" --model-dir "$(LTXS_MODEL_DIR)" --model-label "$(LTXS_MODEL_LABEL)" \
		--mode-args "--dfr --detailing-lora $(LTXS_LORA)" $(LTXS_EXTRA_ARGS) > "$(LTXS_LOG)" 2>&1 & \
		pid=$$!; echo "$$pid" > "$(LTXS_PID)"; \
		for i in $$(seq 1 30); do \
			curl -fsS -m 2 "http://127.0.0.1:$(LTXS_PORT)/health" >/dev/null 2>&1 && { \
				echo "ltx-serve PID $$pid on 127.0.0.1:$(LTXS_PORT) — tailnet: make ltxs-tailnet"; exit 0; }; \
			kill -0 "$$pid" 2>/dev/null || { echo "ltx-serve exited — see $(LTXS_LOG)"; tail -5 "$(LTXS_LOG)"; rm -f "$(LTXS_PID)"; exit 1; }; \
			sleep 1; \
		done; echo "ltx-serve PID $$pid not answering after 30 s — see $(LTXS_LOG)"; exit 1

ltxs-stop: ## Stop the ad-hoc ltx-serve (the LaunchAgent one is managed by the homelab repo)
	@if [ ! -f "$(LTXS_PID)" ]; then echo "No ltx-serve PID file"; exit 0; fi
	@pid=$$(cat "$(LTXS_PID)"); \
	if kill -0 "$$pid" 2>/dev/null; then \
		kill "$$pid"; \
		for i in $$(seq 1 30); do kill -0 "$$pid" 2>/dev/null || break; sleep 1; done; \
		kill -0 "$$pid" 2>/dev/null && { echo "PID $$pid still running after 30 s"; exit 1; }; \
		echo "Stopped ltx-serve PID $$pid"; \
	else echo "PID $$pid not running"; fi; \
	rm -f "$(LTXS_PID)"

ltxs-status: ## Show ltx-serve's queue, the port owner and the tailnet forward
	@curl -fsS -m 3 "http://127.0.0.1:$(LTXS_PORT)/health" 2>/dev/null || echo "  (not answering on $(LTXS_PORT))"
	@echo
	@lsof -nP -iTCP:$(LTXS_PORT) -sTCP:LISTEN 2>/dev/null || echo "  nothing listening on $(LTXS_PORT)"
	@if tailscale serve status 2>/dev/null | grep -q ":$(LTXS_PORT)$$"; then \
		echo "Tailnet: forwarded by tailscale serve (LAN: no)"; else echo "Tailnet: not exposed (make ltxs-tailnet)"; fi

ltxs-tailnet: ## Expose ltx-serve to tailnet peers only (Tailscale Serve TCP forward to loopback)
	@command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI not found"; exit 1; }
	tailscale serve --bg --yes --tcp=$(LTXS_PORT) tcp://127.0.0.1:$(LTXS_PORT)

ltxs-tailnet-off: ## Stop forwarding ltx-serve to the tailnet
	tailscale serve --tcp=$(LTXS_PORT) off