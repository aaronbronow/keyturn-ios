REMOTE_HOST ?= surf-ai
REMOTE_DIR ?= ~/dev/keyturn-ios
SIM_NAME ?= iPhone 18 Pro
SSH_OPTS ?= -o BatchMode=yes -o IdentityAgent=none -o IdentitiesOnly=yes -i $(HOME)/.ssh/id_local
RSYNC_SSH := ssh $(SSH_OPTS)

.PHONY: help sync generate build check test ui-test sim-launch

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-12s %s\n", $$1, $$2}'

sync: ## Rsync keyturn-ios to surf-ai build host
	rsync -avz --delete --exclude '.git' --exclude '*.xcodeproj' -e "$(RSYNC_SSH)" ./ $(REMOTE_HOST):$(REMOTE_DIR)/

generate: sync ## Generate Xcode project via xcodegen on surf-ai
	ssh $(SSH_OPTS) $(REMOTE_HOST) 'export PATH=/opt/homebrew/bin:$$PATH; cd $(REMOTE_DIR) && xcodegen generate'

build: generate ## Build KeyturnApp for iOS Simulator on surf-ai
	ssh $(SSH_OPTS) $(REMOTE_HOST) 'export PATH=/opt/homebrew/bin:$$PATH; cd $(REMOTE_DIR) && xcodebuild -project KeyturnApp.xcodeproj -scheme KeyturnApp -destination "platform=iOS Simulator,name=$(SIM_NAME)" CODE_SIGNING_ALLOWED=NO build'

check: test ## Run unit tests on surf-ai iOS Simulator

test: generate ## Run KeyturnTests unit test suite on surf-ai iOS Simulator
	ssh $(SSH_OPTS) $(REMOTE_HOST) 'export PATH=/opt/homebrew/bin:$$PATH; cd $(REMOTE_DIR) && xcrun simctl boot "$(SIM_NAME)" 2>/dev/null || true; xcodebuild -project KeyturnApp.xcodeproj -scheme KeyturnApp -destination "platform=iOS Simulator,name=$(SIM_NAME)" -only-testing:KeyturnTests CODE_SIGNING_ALLOWED=NO test'

ui-test: generate ## Run KeyturnUITests XCUITest suite on surf-ai iOS Simulator
	ssh $(SSH_OPTS) $(REMOTE_HOST) 'export PATH=/opt/homebrew/bin:$$PATH; cd $(REMOTE_DIR) && xcrun simctl boot "$(SIM_NAME)" 2>/dev/null || true; xcodebuild -project KeyturnApp.xcodeproj -scheme KeyturnApp -destination "platform=iOS Simulator,name=$(SIM_NAME)" -only-testing:KeyturnUITests CODE_SIGNING_ALLOWED=NO test'

sim-launch: build ## Boot simulator, install, and launch KeyturnApp on surf-ai
	ssh $(SSH_OPTS) $(REMOTE_HOST) 'export PATH=/opt/homebrew/bin:$$PATH; xcrun simctl boot "$(SIM_NAME)" 2>/dev/null || true; APP=$$(find ~/Library/Developer/Xcode/DerivedData -path "*/Debug-iphonesimulator/KeyturnApp.app" | head -n 1); xcrun simctl install booted "$$APP" && xcrun simctl launch booted com.packablock.keyturn'
