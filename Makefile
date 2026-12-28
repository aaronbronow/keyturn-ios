REMOTE_HOST ?= surf-ai
REMOTE_DIR ?= ~/dev/keyturn-ios
SIM_NAME ?= iPhone 18 Pro
SSH_OPTS ?= -o BatchMode=yes -o IdentityAgent="$$SSH_AUTH_SOCK"
RSYNC_SSH := ssh $(SSH_OPTS)
IPHONE_UDID ?= 00008110-000650120239801E
USBMUX_ADDR ?= 100.114.84.122:27015
ASC_KEY_PATH ?= $$HOME/.appstoreconnect/private_keys/AuthKey_YNY9528L3L.p8
ASC_KEY_ID ?= YNY9528L3L
ASC_ISSUER_ID ?= 10598ce5-4223-4253-9a48-acd984ddf3e2

.PHONY: help sync generate build check test ui-test sim-launch deploy-iphone

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-14s %s\n", $$1, $$2}'

sync: ## Rsync keyturn-ios to surf-ai build host
	rsync -avz --delete --exclude '.git' --exclude '*.xcodeproj' --exclude 'build/' -e "$(RSYNC_SSH)" ./ $(REMOTE_HOST):$(REMOTE_DIR)/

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

deploy-iphone: generate ## Archive, sign, and install Debug IPA on physical iPhone via surface95 bridge
	ssh $(SSH_OPTS) $(REMOTE_HOST) ' \
		set -euo pipefail; \
		export PATH=/opt/homebrew/bin:$$PATH; \
		cd $(REMOTE_DIR); \
		mkdir -p build; \
		rm -rf build/KeyturnApp-dev.xcarchive build/dev-export; \
		xcodebuild -project KeyturnApp.xcodeproj -scheme KeyturnApp -configuration Debug -destination "generic/platform=iOS" -archivePath build/KeyturnApp-dev.xcarchive CODE_SIGNING_ALLOWED=NO archive; \
		printf "%s\n" "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><dict><key>method</key><string>debugging</string><key>signingStyle</key><string>automatic</string><key>teamID</key><string>C64X2B2J54</string></dict></plist>" > /tmp/ExportOptions-dev.plist; \
		xcodebuild -exportArchive -archivePath build/KeyturnApp-dev.xcarchive -exportPath build/dev-export -exportOptionsPlist /tmp/ExportOptions-dev.plist -allowProvisioningUpdates -authenticationKeyPath "$(ASC_KEY_PATH)" -authenticationKeyID "$(ASC_KEY_ID)" -authenticationKeyIssuerID "$(ASC_ISSUER_ID)"; \
		rm -f /tmp/ExportOptions-dev.plist; \
		if [ ! -x /tmp/pmd3-venv/bin/pymobiledevice3 ]; then /opt/homebrew/bin/python3.12 -m venv /tmp/pmd3-venv && /tmp/pmd3-venv/bin/pip install -q pymobiledevice3; fi; \
		/tmp/pmd3-venv/bin/pymobiledevice3 apps install --usbmux "$(USBMUX_ADDR)" --udid "$(IPHONE_UDID)" $(REMOTE_DIR)/build/dev-export/KeyturnApp.ipa \
	'
