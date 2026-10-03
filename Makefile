.PHONY: generate build run test format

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

format:
	swift format --in-place --recursive App Packages/GridlockKit
