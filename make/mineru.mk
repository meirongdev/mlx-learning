# MinerU — PDF / Office -> Markdown + JSON, served as mineru-api for OpenMAIC (homelab).
#
# OpenMAIC's self-hosted MinerU provider POSTs multipart to <base-url>/file_parse (the sync endpoint of
# mineru-api, MinerU 3.x). Pinned to 3.4.5 as requested; 4.x is a new major (different dependency set,
# e.g. docvortex) that was never tried against OpenMAIC, so re-test before bumping MINERU_VERSION.
#
# Installed per machine, in its own venv (torch + mlx + transformers: do not share the repo's .venv).
# Runs on the M5 Max. Default backend is hybrid-engine (pipeline + MinerU2.5 VLM, MLX on Apple Silicon).
#
# Port: mineru-api defaults to :8000, which is omlx's. This target uses :11236 (next to mlx-serve
# :11234 and ltx-serve :11235).
#
# Network: loopback only. mineru-api has NO authentication of any kind (no key, no token), and macOS
# forces its request concurrency to 1. Never bind 0.0.0.0; tailnet peers reach it through a Tailscale
# Serve TCP forward (`make mineru-tailnet`), which the LAN cannot use. Anyone on the tailnet who can
# reach the forward can upload files and burn the GPU, so turn the forward on deliberately.
#
# Service: `make mineru-agent-install` loads a LaunchAgent (com.meirongdev.mineru-api, rendered from
# scripts/launchd/) that starts at login and restarts on a crash; this Mac auto-logs-in, so that is boot.
# mineru-start/-stop below are the ad-hoc path and refuse to run while the agent holds the port.
# Agent log: ~/.local/var/log/mineru-api.log.
#
# State: everything lives under vendor/mineru/ (gitignored): the venv, mineru.json (model paths, via
# MINERU_TOOLS_CONFIG_JSON, so ~/mineru.json is never touched), output/ (task results, auto-purged
# after MINERU_RETENTION seconds) and the pid/log files.

.PHONY: mineru-install mineru-model-download mineru-start mineru-stop mineru-restart mineru-status mineru-tailnet mineru-tailnet-off mineru-parse \
	mineru-agent-install mineru-agent-uninstall mineru-agent-restart

MINERU_VERSION   ?= 3.4.5
MINERU_EXTRAS    ?= core,mlx
MINERU_PYTHON_V  ?= 3.13
MINERU_DIR       ?= vendor/mineru
MINERU_VENV      ?= $(MINERU_DIR)/.venv
MINERU_BIN       ?= $(MINERU_VENV)/bin
MINERU_CONFIG    ?= $(abspath $(MINERU_DIR)/mineru.json)
MINERU_OUTPUT    ?= $(abspath $(MINERU_DIR)/output)
MINERU_PORT      ?= 11236
MINERU_PID       ?= $(MINERU_DIR)/mineru-api.pid
MINERU_LOG       ?= $(MINERU_DIR)/mineru-api.log
MINERU_RETENTION ?= 3600
# Preload the VLM at startup so the first request from the homelab does not pay the model load.
MINERU_START_ARGS ?= --enable-vlm-preload true

MINERU_AGENT_LABEL    ?= com.meirongdev.mineru-api
MINERU_AGENT_PLIST    ?= $(HOME)/Library/LaunchAgents/$(MINERU_AGENT_LABEL).plist
MINERU_AGENT_TEMPLATE ?= scripts/launchd/$(MINERU_AGENT_LABEL).plist.in
MINERU_AGENT_LOG      ?= $(HOME)/.local/var/log/mineru-api.log
MINERU_AGENT_TARGET    = gui/$(shell id -u)/$(MINERU_AGENT_LABEL)

# Env every mineru entry point needs to find the weights and write under vendor/mineru/.
MINERU_ENV = MINERU_TOOLS_CONFIG_JSON="$(MINERU_CONFIG)" MINERU_API_OUTPUT_ROOT="$(MINERU_OUTPUT)" \
	MINERU_API_TASK_RETENTION_SECONDS=$(MINERU_RETENTION)

##@ MinerU (PDF -> Markdown API for OpenMAIC, port 11236)

mineru-install: ## Create vendor/mineru/.venv and install the pinned MinerU (MINERU_VERSION, 3.4.5) with uv
	@mkdir -p "$(MINERU_DIR)"
	@test -x "$(MINERU_BIN)/python" || $(UV) venv "$(MINERU_VENV)" --python $(MINERU_PYTHON_V)
	@# `six` is imported by mineru/model/utils/pytorchocr/data/imaug/operators.py but 3.4.5 does not declare it;
	@# without it every parse fails with a misleading "hybrid-mlx-engine requires ... torch" 409.
	@$(UV) pip install --python "$(MINERU_BIN)/python" "mineru[$(MINERU_EXTRAS)]==$(MINERU_VERSION)" six
	@$(MINERU_BIN)/python -I -c "import importlib.metadata as m; print('mineru', m.version('mineru'), '/ mlx', m.version('mlx'))"

mineru-model-download: ## Download the pipeline + VLM weights from HuggingFace (several GB) and write mineru.json
	@test -x "$(MINERU_BIN)/mineru-models-download" || { echo "MinerU not installed. Run: make mineru-install"; exit 1; }
	$(MINERU_ENV) $(MINERU_BIN)/mineru-models-download -s huggingface -m all

mineru-start: ## Start mineru-api on 127.0.0.1:MINERU_PORT (hybrid-engine; no auth, see header)
	@test -x "$(MINERU_BIN)/mineru-api" || { echo "MinerU not installed. Run: make mineru-install"; exit 1; }
	@test -s "$(MINERU_CONFIG)" || { echo "No $(MINERU_CONFIG): run make mineru-model-download"; exit 1; }
	@if lsof -nP -iTCP:$(MINERU_PORT) -sTCP:LISTEN >/dev/null 2>&1; then \
		echo "Port $(MINERU_PORT) already in use:"; lsof -nP -iTCP:$(MINERU_PORT) -sTCP:LISTEN; exit 1; fi
	@mkdir -p "$(MINERU_OUTPUT)"
	@$(MINERU_ENV) MINERU_MODEL_SOURCE=local nohup "$(MINERU_BIN)/mineru-api" --host 127.0.0.1 --port $(MINERU_PORT) $(MINERU_START_ARGS) > "$(MINERU_LOG)" 2>&1 & \
		pid=$$!; echo "$$pid" > "$(MINERU_PID)"; \
		for i in $$(seq 1 120); do \
			curl -fsS -m 2 "http://127.0.0.1:$(MINERU_PORT)/health" >/dev/null 2>&1 && { \
				echo "mineru-api PID $$pid on 127.0.0.1:$(MINERU_PORT) — tailnet: make mineru-tailnet"; exit 0; }; \
			kill -0 "$$pid" 2>/dev/null || { echo "mineru-api exited — see $(MINERU_LOG)"; tail -8 "$(MINERU_LOG)"; rm -f "$(MINERU_PID)"; exit 1; }; \
			sleep 1; \
		done; echo "mineru-api PID $$pid not healthy after 120 s — see $(MINERU_LOG)"; exit 1

mineru-stop: ## Stop the ad-hoc mineru-api (the LaunchAgent one: make mineru-agent-uninstall)
	@if [ ! -f "$(MINERU_PID)" ]; then echo "No ad-hoc mineru-api PID file (a loaded LaunchAgent is stopped by make mineru-agent-uninstall)"; exit 0; fi
	@pid=$$(cat "$(MINERU_PID)"); \
	if kill -0 "$$pid" 2>/dev/null; then \
		kill "$$pid"; \
		for i in $$(seq 1 30); do kill -0 "$$pid" 2>/dev/null || break; sleep 1; done; \
		kill -0 "$$pid" 2>/dev/null && { echo "PID $$pid still running after 30 s"; exit 1; }; \
		echo "Stopped mineru-api PID $$pid"; \
	else echo "PID $$pid not running"; fi; \
	rm -f "$(MINERU_PID)"

mineru-restart: mineru-stop mineru-start ## Restart mineru-api

mineru-status: ## Show mineru-api health, the port owner and the tailnet forward
	@curl -fsS -m 3 "http://127.0.0.1:$(MINERU_PORT)/health" 2>/dev/null || echo "  (not answering on $(MINERU_PORT))"
	@echo
	@lsof -nP -iTCP:$(MINERU_PORT) -sTCP:LISTEN 2>/dev/null || echo "  nothing listening on $(MINERU_PORT)"
	@if launchctl print $(MINERU_AGENT_TARGET) >/dev/null 2>&1; then \
		echo "LaunchAgent: loaded —$$(launchctl print $(MINERU_AGENT_TARGET) | grep -E '^[[:space:]]+(state|pid) =' | head -2 | tr -s '[:space:]' ' ')"; \
	else echo "LaunchAgent: not installed (make mineru-agent-install)"; fi
	@if tailscale serve status 2>/dev/null | grep -q ":$(MINERU_PORT) "; then \
		echo "Tailnet: forwarded by tailscale serve (LAN: no)"; else echo "Tailnet: not exposed (make mineru-tailnet)"; fi

mineru-tailnet: ## Expose mineru-api to tailnet peers only (Tailscale Serve TCP forward to loopback; the API has no auth)
	@command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI not found"; exit 1; }
	tailscale serve --bg --yes --tcp=$(MINERU_PORT) tcp://127.0.0.1:$(MINERU_PORT)

mineru-tailnet-off: ## Stop forwarding mineru-api to the tailnet
	tailscale serve --tcp=$(MINERU_PORT) off

mineru-parse: ## Parse FILE=<pdf|image|docx|pptx|xlsx> through the running API -> artifacts/mineru/
	@test -n "$(FILE)" || { echo "Usage: make mineru-parse FILE=path/to/doc.pdf"; exit 1; }
	@mkdir -p artifacts/mineru
	$(MINERU_ENV) $(MINERU_BIN)/mineru -p "$(FILE)" -o artifacts/mineru --api-url http://127.0.0.1:$(MINERU_PORT)

mineru-agent-install: ## Install + load the LaunchAgent: starts at login, restarts on a crash (stop any ad-hoc instance first)
	@test -x "$(MINERU_BIN)/mineru-api" || { echo "MinerU not installed. Run: make mineru-install"; exit 1; }
	@test -s "$(MINERU_CONFIG)" || { echo "No $(MINERU_CONFIG): run make mineru-model-download"; exit 1; }
	@# A reinstall unloads our own agent first, so its own port does not count as "in use".
	@launchctl bootout $(MINERU_AGENT_TARGET) 2>/dev/null; true
	@if lsof -nP -iTCP:$(MINERU_PORT) -sTCP:LISTEN >/dev/null 2>&1; then \
		echo "Port $(MINERU_PORT) is held by another process (an ad-hoc instance? make mineru-stop):"; \
		lsof -nP -iTCP:$(MINERU_PORT) -sTCP:LISTEN; exit 1; fi
	@mkdir -p "$(dir $(MINERU_AGENT_PLIST))" "$(dir $(MINERU_AGENT_LOG))" "$(MINERU_OUTPUT)"
	@sed -e 's|@REPO@|$(CURDIR)|g' -e 's|@HOME@|$(HOME)|g' -e 's|@PORT@|$(MINERU_PORT)|g' "$(MINERU_AGENT_TEMPLATE)" > "$(MINERU_AGENT_PLIST)"
	@plutil -lint "$(MINERU_AGENT_PLIST)"
	@launchctl bootstrap gui/$$(id -u) "$(MINERU_AGENT_PLIST)"
	@for i in $$(seq 1 120); do \
		curl -fsS -m 2 "http://127.0.0.1:$(MINERU_PORT)/health" >/dev/null 2>&1 && { echo "LaunchAgent $(MINERU_AGENT_LABEL) is serving on 127.0.0.1:$(MINERU_PORT) — log: $(MINERU_AGENT_LOG)"; exit 0; }; \
		sleep 1; \
	done; echo "Loaded, but /health did not answer within 120 s — see $(MINERU_AGENT_LOG)"; exit 1

mineru-agent-uninstall: ## Unload the LaunchAgent and delete its plist
	@launchctl bootout $(MINERU_AGENT_TARGET) 2>/dev/null; true
	@rm -f "$(MINERU_AGENT_PLIST)"
	@echo "LaunchAgent $(MINERU_AGENT_LABEL) unloaded and $(MINERU_AGENT_PLIST) removed"

mineru-agent-restart: ## Restart the LaunchAgent's mineru-api (launchctl kickstart -k)
	@launchctl kickstart -k $(MINERU_AGENT_TARGET)
	@for i in $$(seq 1 120); do \
		curl -fsS -m 2 "http://127.0.0.1:$(MINERU_PORT)/health" >/dev/null 2>&1 && { echo "mineru-api restarted and healthy"; exit 0; }; \
		sleep 1; \
	done; echo "/health did not answer within 120 s — see $(MINERU_AGENT_LOG)"; exit 1
