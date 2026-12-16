# Earshot: build, test, install.
DERIVED := build
APP := $(DERIVED)/Build/Products/Release/Earshot.app
PACKAGES := $(DERIVED)/SourcePackages

# Signing. "-" is an ad-hoc signature: it works without an Apple account, but macOS asks for the permissions again
# after every build. To keep them, put your certificate into Local.mk (not in git):
#   SIGN_IDENTITY = Apple Development
#   DEVELOPMENT_TEAM = ABCDE12345
SIGN_IDENTITY ?= -
DEVELOPMENT_TEAM ?=
-include Local.mk

.PHONY: server project app test cli install run icon clean

# The built-in assistant; built once, then only when the pinned version changes.
server:
	scripts/build-llama-server.sh

project: server
	xcodegen generate --quiet

app: project
	xcodebuild -project Earshot.xcodeproj -scheme Earshot -configuration Release \
		-destination "platform=macOS,arch=arm64" -derivedDataPath $(DERIVED) -clonedSourcePackagesDirPath $(PACKAGES) \
		CODE_SIGN_IDENTITY="$(SIGN_IDENTITY)" DEVELOPMENT_TEAM="$(DEVELOPMENT_TEAM)" $(XCODEBUILD_SETTINGS) -quiet build

test:
	cd EarshotKit && swift test

cli:
	cd EarshotKit && swift build -c release --product earshot-cli
	@echo "EarshotKit/.build/release/earshot-cli"

install: app
	rm -rf /Applications/Earshot.app
	cp -R $(APP) /Applications/Earshot.app
	@echo "Installed: /Applications/Earshot.app"

run: install
	open /Applications/Earshot.app

icon:
	swift scripts/make-icon.swift Earshot/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf $(DERIVED) Earshot.xcodeproj EarshotKit/.build
