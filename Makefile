# Common tasks. Run `make help` to list them.
IOS_SIM  ?= iPhone 16
TVOS_SIM ?= Apple TV

.PHONY: help bootstrap project open build test-core test test-ios test-tvos content-check clean

help:
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  %-14s %s\n", $$1, $$2}'

bootstrap: ## Install XcodeGen and generate the Xcode project
	@command -v xcodegen >/dev/null || brew install xcodegen
	$(MAKE) project

project: ## Regenerate RuckusRoom.xcodeproj from project.yml
	xcodegen generate

open: project ## Generate and open in Xcode
	open RuckusRoom.xcodeproj

build: ## Compile both apps for generic devices (no signing, no simulator needed)
	xcodebuild build -project RuckusRoom.xcodeproj -scheme RuckusRoomController \
	  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet
	xcodebuild build -project RuckusRoom.xcodeproj -scheme RuckusRoomTV \
	  -destination 'generic/platform=tvOS' CODE_SIGNING_ALLOWED=NO -quiet

test-core: ## Fast: run RuckusCore unit tests on macOS (no simulator)
	cd RuckusCore && swift test

test-ios: ## Run tests on the iOS simulator (override with IOS_SIM="iPhone 17")
	xcodebuild test -project RuckusRoom.xcodeproj -scheme RuckusRoomController \
	  -destination 'platform=iOS Simulator,name=$(IOS_SIM)' -quiet

test-tvos: ## Build the tvOS app and run tests on the Apple TV simulator
	xcodebuild test -project RuckusRoom.xcodeproj -scheme RuckusRoomTV \
	  -destination 'platform=tvOS Simulator,name=$(TVOS_SIM)' -quiet

test: build test-core ## Compile both apps and run core tests (no simulator)

content-check: ## Validate every JSON file under Content/
	@CI_PRIMARY_REPOSITORY_PATH=$(CURDIR) sh ci_scripts/ci_pre_xcodebuild.sh

clean: ## Remove local build products
	rm -rf RuckusCore/.build DerivedData
