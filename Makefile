.PHONY: generate build run test integration format

APP := .build/xcode/Build/Products/Debug/Gridlock.app

generate:
	xcodegen generate --quiet

build: generate
	xcodebuild -project Gridlock.xcodeproj -scheme Gridlock -configuration Debug -derivedDataPath .build/xcode -quiet build

run: build
	-pkill -x Gridlock
	open $(APP)

test:
	cd Packages/GridlockKit && swift test

# Drives the real app with TextEdit and Finder. Do not touch the mouse while it runs.
integration: build
	cd Packages/GridlockKit && swift run GridlockIntegration $(CURDIR)/$(APP)

format:
	swift format --in-place --recursive App Packages/GridlockKit
