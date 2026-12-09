# mlx-serve — image, video and music generation (ddalcu/mlx-serve, MIT).
#
# A prebuilt Zig/MLX server with media endpoints omlx does not have:
#   POST /v1/images/generations      FLUX.2 klein, Qwen-Image-2.1, Krea-2, Mage-Flow, Ming-Image
#   POST /v1/video/generations       LTX 2.3 / 2.5 (base64 rgb8 frames + pcm audio; mux them yourself)
#   POST /v1/audio/music-generations ACE-Step 1.5, MiniMax Music 3
# Models live in its own store (~/.mlx-serve/models/<org>/<repo>), not in models/,
# so omlx never tries to classify them. Pull with `make mlxserve-pull MLXS_REPO=org/repo`.
#
# Memory: on the M2 Pro omlx is capped at 10 GB (~/.omlx/settings.json), and this
# server plans within MLXS_GPU_CEILING_GIB (17) of the 27 GB wired limit, one model
# at a time — 17 because Qwen-Image-2.1 needs 15.8 GB. Keep the two summing to <= 27.
# Its LTX video packs do not fit a 32 GB Mac (they stay resident); video runs through make/ltx.mk.
#
# Network: the server binds loopback only; tailnet peers reach it through a Tailscale Serve TCP
# forward (`make mlxserve-tailnet`), which the LAN cannot use. Never bind 0.0.0.0 — it has no API key.

.PHONY: mlxserve-install mlxserve-pull mlxserve-start mlxserve-stop mlxserve-status mlxserve-logs \
	mlxserve-tailnet mlxserve-tailnet-off

MLXS_BIN              ?= mlx-serve
MLXS_MODEL_DIR        ?= $(HOME)/.mlx-serve/models
# mlx-serve's own default is 0.0.0.0 with no key. Keep loopback; mlxserve-tailnet forwards to it.
MLXS_HOST             ?= 127.0.0.1
MLXS_PORT             ?= 11234
MLXS_GPU_CEILING_GIB  ?= 17
MLXS_PID              ?= mlx-serve.pid
MLXS_LOG              ?= mlx-serve.log
MLXS_REPO             ?=
MLXS_EXTRA_ARGS       ?= --max-resident-models 1 --idle-evict-secs 900

##@ mlx-serve (image / video / music generation, port 11234)

mlxserve-install: ## Install mlx-serve from its Homebrew tap (prebuilt binary)
	@command -v $(MLXS_BIN) >/dev/null 2>&1 && { echo "mlx-serve already installed: $$($(MLXS_BIN) --version 2>/dev/null | head -1)"; exit 0; }; \
	brew tap ddalcu/mlx-serve https://github.com/ddalcu/mlx-serve && \
	HOMEBREW_NO_AUTO_UPDATE=1 brew install ddalcu/mlx-serve/mlx-serve || { \
		echo "If brew refused an untrusted third-party tap, review it and run: brew trust ddalcu/mlx-serve"; exit 1; }

mlxserve-pull: ## Download MLXS_REPO=org/repo into the mlx-serve model store
	@bash scripts/detect_machine.sh
	@if [ -z "$(strip $(MLXS_REPO))" ]; then echo "Pass MLXS_REPO=org/repo (catalog: docs/models-m2pro.md#generation-models)"; exit 1; fi
	$(MLXS_BIN) pull "$(MLXS_REPO)"

mlxserve-start: ## Start mlx-serve on MLXS_HOST:MLXS_PORT, models loaded on demand
	@bash scripts/detect_machine.sh
	@command -v $(MLXS_BIN) >/dev/null 2>&1 || { echo "mlx-serve not found. Run: make mlxserve-install"; exit 1; }
	@if [ -f "$(MLXS_PID)" ] && kill -0 "$$(cat "$(MLXS_PID)")" 2>/dev/null; then \
		echo "mlx-serve already running with PID $$(cat "$(MLXS_PID)")"; exit 0; \
	fi
	@if lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN >/dev/null 2>&1; then \
		echo "Port $(MLXS_PORT) already in use:"; lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN; exit 1; \
	fi
	@nohup $(MLXS_BIN) --serve --model-dir "$(MLXS_MODEL_DIR)" \
		--host "$(MLXS_HOST)" --port "$(MLXS_PORT)" \
		--gpu-ceiling-gib $(MLXS_GPU_CEILING_GIB) --log-file "$(MLXS_LOG)" \
		$(MLXS_EXTRA_ARGS) >/dev/null 2>&1 & \
	pid=$$!; echo "$$pid" > "$(MLXS_PID)"; \
	for i in $$(seq 1 60); do \
		curl -fsS -m 2 "http://127.0.0.1:$(MLXS_PORT)/v1/models" >/dev/null 2>&1 && { \
			echo "mlx-serve PID $$pid healthy on $(MLXS_HOST):$(MLXS_PORT) (ceiling $(MLXS_GPU_CEILING_GIB) GiB)"; exit 0; }; \
		kill -0 "$$pid" 2>/dev/null || { echo "mlx-serve exited — see $(MLXS_LOG)"; rm -f "$(MLXS_PID)"; exit 1; }; \
		sleep 1; \
	done; echo "mlx-serve PID $$pid not answering after 60 s — see $(MLXS_LOG)"; exit 1

mlxserve-stop: ## Stop mlx-serve
	@if [ ! -f "$(MLXS_PID)" ]; then echo "No mlx-serve PID file"; exit 0; fi
	@pid=$$(cat "$(MLXS_PID)"); \
	if kill -0 "$$pid" 2>/dev/null; then \
		kill "$$pid"; \
		for i in $$(seq 1 30); do kill -0 "$$pid" 2>/dev/null || break; sleep 1; done; \
		if kill -0 "$$pid" 2>/dev/null; then echo "PID $$pid still running after 30 s"; exit 1; fi; \
		echo "Stopped mlx-serve PID $$pid"; \
	else echo "PID $$pid not running"; fi; \
	rm -f "$(MLXS_PID)"

mlxserve-status: ## Show mlx-serve PID, port and the models it can serve
	@if [ -f "$(MLXS_PID)" ]; then echo "PID: $$(cat "$(MLXS_PID)")"; else echo "PID: not running"; fi
	@lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN || true
	@curl -fsS -m 3 "http://127.0.0.1:$(MLXS_PORT)/v1/models" 2>/dev/null \
		| python3 -c 'import json,sys; [print("  " + m["id"]) for m in json.load(sys.stdin).get("data", [])]' \
		|| echo "  (server not answering)"
	@if tailscale serve status 2>/dev/null | grep -q ":$(MLXS_PORT)$$"; then \
		echo "Tailnet: forwarded by tailscale serve (LAN: no)"; else echo "Tailnet: not exposed (make mlxserve-tailnet)"; fi

mlxserve-logs: ## Tail the mlx-serve log
	@tail -n 200 "$(MLXS_LOG)"

mlxserve-tailnet: ## Expose mlx-serve to tailnet peers only (Tailscale Serve TCP forward to loopback)
	@command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI not found"; exit 1; }
	@case "$(MLXS_HOST)" in 127.0.0.1|localhost) ;; *) echo "MLXS_HOST=$(MLXS_HOST): the forward targets 127.0.0.1, bind there"; exit 1;; esac
	tailscale serve --bg --yes --tcp=$(MLXS_PORT) tcp://127.0.0.1:$(MLXS_PORT)

mlxserve-tailnet-off: ## Stop forwarding mlx-serve to the tailnet
	tailscale serve --tcp=$(MLXS_PORT) off
