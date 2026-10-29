.PHONY: generate build run test integration format release

APP := .build/xcode/Build/Products/Debug/Gridlock.app
# Every build also replaces this copy, so the latest build is always in Applications.
INSTALLED := /Applications/Gridlock.app

generate:
	xcodegen generate --quiet

build: generate
	xcodebuild -project Gridlock.xcodeproj -scheme Gridlock -configuration Debug -derivedDataPath .build/xcode -quiet build
	rm -rf $(INSTALLED)
	ditto $(APP) $(INSTALLED)

run: build
	-pkill -x Gridlock
	open $(INSTALLED)

test:
	cd Packages/GridlockKit && swift test

# Drives the real app with TextEdit and Finder. Do not touch the mouse while it runs.
integration: build
	cd Packages/GridlockKit && swift run GridlockIntegration $(CURDIR)/$(APP)

format:
	swift format --in-place --recursive App Packages/GridlockKit

# Signed, notarized zip and cask in .build/release. Usage: make release VERSION=0.1.0
# Needs TEAM_ID and NOTARY_PROFILE in the environment (see scripts/release.sh).
release:
	scripts/release.sh $(VERSION)
