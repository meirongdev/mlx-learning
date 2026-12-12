# mlx-serve — image and music generation on the M2 Pro (ddalcu/mlx-serve, MIT).
#
# A prebuilt Zig/MLX server with media endpoints omlx does not have:
#   POST /v1/images/generations      FLUX.2 klein, Qwen-Image-2.1, Krea-2, Mage-Flow, Ming-Image
#   POST /v1/video/generations       LTX 2.3 / 2.5 (base64 rgb8 frames + pcm audio; mux them yourself)
#   POST /v1/audio/music-generations ACE-Step 1.5, MiniMax Music 3
# Models live in its own store (~/.mlx-serve/models/<org>/<repo>), not in models/,
# so omlx never tries to classify them. Pull with `make mlxserve-pull MLXS_REPO=org/repo`.
#
# The service is a LaunchAgent (com.meirongdev.mlx-serve, KeepAlive) that the homelab repo writes and keeps
# (`cd macbook/ansible && just mlx-serve`): plist, flags, and the API key from Vault. It is the upstream of the
# gateway's m2/* aliases. When that plist is installed, mlxserve-start / mlxserve-stop load and unload the
# LaunchAgent (a plain kill is undone by KeepAlive); without it they run an ad-hoc copy under nohup.
#
# Memory: on the M2 Pro omlx is capped at 8 GB (~/.omlx/settings.json) and this server plans within 19 GiB of
# the 27 GB wired limit, one model at a time. 19 because Qwen-Image-2.1 (15.8 GB resident) is refused at 17:
# its preflight wants ~18.8 GB free. Keep the two summing to <= 27. The LaunchAgent takes its value from the
# playbook's mlxs_gpu_ceiling_gib, not from MLXS_GPU_CEILING_GIB here: change both together.
# Its LTX video packs do not fit a 32 GB Mac (they stay resident); video runs through make/ltx.mk.
#
# Network: loopback only; tailnet peers reach it through a Tailscale Serve TCP forward
# (`make mlxserve-tailnet`), which the LAN cannot use. Never bind 0.0.0.0. Every request needs the key in
# MLXS_KEY_FILE, loopback included (--api-key-strict): a forwarded connection looks local to the server.

.PHONY: mlxserve-install mlxserve-pull mlxserve-start mlxserve-stop mlxserve-status mlxserve-logs \
	mlxserve-tailnet mlxserve-tailnet-off

MLXS_BIN              ?= mlx-serve
MLXS_MODEL_DIR        ?= $(HOME)/.mlx-serve/models
# mlx-serve's own default is 0.0.0.0. Keep loopback; mlxserve-tailnet forwards to it.
MLXS_HOST             ?= 127.0.0.1
MLXS_PORT             ?= 11234
MLXS_GPU_CEILING_GIB  ?= 19
MLXS_KEY_FILE         ?= $(HOME)/.mlx-serve/api-key
MLXS_LABEL            ?= com.meirongdev.mlx-serve
MLXS_PLIST            ?= $(HOME)/Library/LaunchAgents/$(MLXS_LABEL).plist
MLXS_SERVICE_LOG      ?= $(HOME)/.local/var/log/mlx-serve.log
MLXS_PID              ?= mlx-serve.pid
MLXS_LOG              ?= mlx-serve.log
MLXS_REPO             ?=
MLXS_EXTRA_ARGS       ?= --max-resident-models 1 --idle-evict-secs 900

# Shell snippets for the recipes: is the LaunchAgent loaded; send the key as a header without putting it in argv.
MLXS_LOADED            = launchctl print "gui/$$(id -u)/$(MLXS_LABEL)" >/dev/null 2>&1
MLXS_CURL              = printf 'Authorization: Bearer %s\n' "$$(cat "$(MLXS_KEY_FILE)" 2>/dev/null)" | curl -fsS -H @-

##@ mlx-serve (image / music generation, port 11234)

mlxserve-install: ## Install mlx-serve from its Homebrew tap (prebuilt binary)
	@command -v $(MLXS_BIN) >/dev/null 2>&1 && { echo "mlx-serve already installed: $$($(MLXS_BIN) --version 2>/dev/null | head -1)"; exit 0; }; \
	brew tap ddalcu/mlx-serve https://github.com/ddalcu/mlx-serve && \
	HOMEBREW_NO_AUTO_UPDATE=1 brew install ddalcu/mlx-serve/mlx-serve || { \
		echo "If brew refused an untrusted third-party tap, review it and run: brew trust ddalcu/mlx-serve"; exit 1; }

mlxserve-pull: ## Download MLXS_REPO=org/repo into the mlx-serve model store
	@bash scripts/detect_machine.sh
	@if [ -z "$(strip $(MLXS_REPO))" ]; then echo "Pass MLXS_REPO=org/repo (catalog: docs/models-m2pro.md#generation-models)"; exit 1; fi
	$(MLXS_BIN) pull "$(MLXS_REPO)"

mlxserve-start: ## Start mlx-serve: load its LaunchAgent if installed, else run it ad hoc (both need MLXS_KEY_FILE)
	@bash scripts/detect_machine.sh
	@command -v $(MLXS_BIN) >/dev/null 2>&1 || { echo "mlx-serve not found. Run: make mlxserve-install"; exit 1; }
	@test -s "$(MLXS_KEY_FILE)" || { echo "No API key at $(MLXS_KEY_FILE). The homelab playbook writes it: cd macbook/ansible && just mlx-serve"; exit 1; }
	@pid=""; \
	if [ -f "$(MLXS_PLIST)" ]; then \
		log="$(MLXS_SERVICE_LOG)"; \
		if $(MLXS_LOADED); then echo "LaunchAgent $(MLXS_LABEL) is already loaded"; \
		else \
			if lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN >/dev/null 2>&1; then \
				echo "Port $(MLXS_PORT) is held by another process; stop it first:"; lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN; exit 1; fi; \
			launchctl bootstrap "gui/$$(id -u)" "$(MLXS_PLIST)" || exit 1; \
			echo "Loaded LaunchAgent $(MLXS_LABEL)"; \
		fi; \
	else \
		log="$(MLXS_LOG)"; \
		if [ -f "$(MLXS_PID)" ] && kill -0 "$$(cat "$(MLXS_PID)")" 2>/dev/null; then \
			echo "mlx-serve already running with PID $$(cat "$(MLXS_PID)")"; exit 0; fi; \
		if lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN >/dev/null 2>&1; then \
			echo "Port $(MLXS_PORT) already in use:"; lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN; exit 1; fi; \
		nohup $(MLXS_BIN) --serve --model-dir "$(MLXS_MODEL_DIR)" \
			--host "$(MLXS_HOST)" --port "$(MLXS_PORT)" \
			--gpu-ceiling-gib $(MLXS_GPU_CEILING_GIB) --log-file "$(MLXS_LOG)" \
			--api-key-file "$(MLXS_KEY_FILE)" --api-key-strict \
			$(MLXS_EXTRA_ARGS) >/dev/null 2>&1 & \
		pid=$$!; echo "$$pid" > "$(MLXS_PID)"; \
	fi; \
	for i in $$(seq 1 60); do \
		$(MLXS_CURL) -m 2 "http://127.0.0.1:$(MLXS_PORT)/v1/models" >/dev/null 2>&1 && { \
			echo "mlx-serve healthy on 127.0.0.1:$(MLXS_PORT)$${pid:+ (PID $$pid)}"; exit 0; }; \
		if [ -n "$$pid" ] && ! kill -0 "$$pid" 2>/dev/null; then \
			echo "mlx-serve exited — see $$log"; rm -f "$(MLXS_PID)"; exit 1; fi; \
		sleep 1; \
	done; echo "mlx-serve not answering after 60 s (or the key in $(MLXS_KEY_FILE) was refused) — see $$log"; exit 1

mlxserve-stop: ## Stop mlx-serve: the ad-hoc copy, and unload the LaunchAgent (until mlxserve-start or next login)
	@stopped=""; \
	if [ -f "$(MLXS_PID)" ]; then \
		pid=$$(cat "$(MLXS_PID)"); \
		if kill -0 "$$pid" 2>/dev/null; then \
			kill "$$pid"; \
			for i in $$(seq 1 30); do kill -0 "$$pid" 2>/dev/null || break; sleep 1; done; \
			if kill -0 "$$pid" 2>/dev/null; then echo "PID $$pid still running after 30 s"; exit 1; fi; \
			echo "Stopped ad-hoc mlx-serve PID $$pid"; stopped=1; \
		fi; \
		rm -f "$(MLXS_PID)"; \
	fi; \
	if $(MLXS_LOADED); then \
		launchctl bootout "gui/$$(id -u)/$(MLXS_LABEL)" || exit 1; \
		for i in $$(seq 1 30); do lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN >/dev/null 2>&1 || break; sleep 1; done; \
		echo "Unloaded LaunchAgent $(MLXS_LABEL); it comes back with make mlxserve-start or at the next login"; stopped=1; \
	fi; \
	[ -n "$$stopped" ] || echo "mlx-serve is not running"

mlxserve-status: ## Show how mlx-serve runs (LaunchAgent or ad hoc), its GPU ceiling, models, and the tailnet forward
	@if $(MLXS_LOADED); then \
		echo "Service: LaunchAgent $(MLXS_LABEL), PID $$(launchctl list | awk '$$3 == "$(MLXS_LABEL)" {print $$1}')"; \
	elif [ -f "$(MLXS_PID)" ] && kill -0 "$$(cat "$(MLXS_PID)")" 2>/dev/null; then \
		echo "Service: ad hoc, PID $$(cat "$(MLXS_PID)")"; \
	elif [ -f "$(MLXS_PLIST)" ]; then echo "Service: LaunchAgent installed but not loaded (make mlxserve-start)"; \
	else echo "Service: not running"; fi
	@lsof -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN || true
	@pid=$$(lsof -t -nP -iTCP:$(MLXS_PORT) -sTCP:LISTEN 2>/dev/null | head -1); \
	if [ -n "$$pid" ]; then \
		echo "GPU ceiling: $$(ps -o command= -p $$pid | sed -n 's/.*--gpu-ceiling-gib \([0-9.]*\).*/\1/p') GiB (omlx's cap and this must sum to <= 27)"; fi
	@$(MLXS_CURL) -m 3 "http://127.0.0.1:$(MLXS_PORT)/v1/models" 2>/dev/null \
		| python3 -c 'import json,sys; [print("  " + m["id"]) for m in json.load(sys.stdin).get("data", [])]' 2>/dev/null \
		|| echo "  (not answering, or the key in $(MLXS_KEY_FILE) was refused)"
	@if tailscale serve status 2>/dev/null | grep -q ":$(MLXS_PORT)$$"; then \
		echo "Tailnet: forwarded by tailscale serve (LAN: no)"; else echo "Tailnet: not exposed (make mlxserve-tailnet)"; fi

mlxserve-logs: ## Tail the mlx-serve log (the LaunchAgent's when it is loaded, else the ad-hoc one)
	@if $(MLXS_LOADED); then tail -n 200 "$(MLXS_SERVICE_LOG)"; else tail -n 200 "$(MLXS_LOG)"; fi

mlxserve-tailnet: ## Expose mlx-serve to tailnet peers only (Tailscale Serve TCP forward to loopback)
	@command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI not found"; exit 1; }
	@case "$(MLXS_HOST)" in 127.0.0.1|localhost) ;; *) echo "MLXS_HOST=$(MLXS_HOST): the forward targets 127.0.0.1, bind there"; exit 1;; esac
	tailscale serve --bg --yes --tcp=$(MLXS_PORT) tcp://127.0.0.1:$(MLXS_PORT)

mlxserve-tailnet-off: ## Stop forwarding mlx-serve to the tailnet
	tailscale serve --tcp=$(MLXS_PORT) off
