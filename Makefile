.PHONY: help check

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-10s %s\n", $$1, $$2}'

check: ## Run iOS unit tests (or report uninitialized Xcode scaffold)
	@if [ -f Package.swift ]; then swift test; else echo "keyturn-ios: Xcode/Swift project not initialized yet (skipping tests)"; fi
