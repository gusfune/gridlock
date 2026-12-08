.PHONY: generate build run install test integration format release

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

# Builds Release and replaces /Applications/Gridlock.app. The old copy goes to the Trash, so the
# install can be undone. Gridlock quits first, so it gives back the windows it hid.
install: generate
	xcodebuild -project Gridlock.xcodeproj -scheme Gridlock -configuration Release -derivedDataPath .build/xcode -quiet build
	-osascript -e 'tell application id "com.duckrubberduck.gridlock" to quit'
	@for i in $$(seq 1 20); do pgrep -x Gridlock >/dev/null || break; sleep 0.5; done
	@# A bundle swapped under a running Gridlock leaves it unable to observe new apps.
	@if pgrep -x Gridlock >/dev/null; then echo "Gridlock did not quit; install stopped." >&2; exit 1; fi
	@if [ -d /Applications/Gridlock.app ]; then mv /Applications/Gridlock.app "$$HOME/.Trash/Gridlock-$$(date +%Y%m%d-%H%M%S).app"; fi
	ditto .build/xcode/Build/Products/Release/Gridlock.app /Applications/Gridlock.app
	open /Applications/Gridlock.app

test:
	cd Packages/GridlockKit && swift test

# Drives the real app with TextEdit and Finder. Do not touch the mouse while it runs.
integration: build
	cd Packages/GridlockKit && swift run GridlockIntegration $(CURDIR)/$(APP)

format:
	swift format --in-place --recursive App Packages/GridlockKit

# Signed, notarized zip, dmg, appcast.xml, and cask in .build/release. Usage: make release VERSION=0.1.0
# Needs TEAM_ID and NOTARY_PROFILE in the environment (see scripts/release.sh).
release:
	scripts/release.sh $(VERSION)
