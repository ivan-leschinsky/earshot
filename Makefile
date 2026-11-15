# Earshot: сборка, тесты, установка.
DERIVED := build
APP := $(DERIVED)/Build/Products/Release/Earshot.app

.PHONY: project app test cli install run icon clean

project:
	xcodegen generate --quiet

app: project
	xcodebuild -project Earshot.xcodeproj -scheme Earshot -configuration Release \
		-derivedDataPath $(DERIVED) -quiet build

test:
	cd EarshotKit && swift test

cli:
	cd EarshotKit && swift build -c release --product earshot-cli
	@echo "EarshotKit/.build/release/earshot-cli"

install: app
	rm -rf /Applications/Earshot.app
	cp -R $(APP) /Applications/Earshot.app
	@echo "Установлено: /Applications/Earshot.app"

run: install
	open /Applications/Earshot.app

icon:
	swift scripts/make-icon.swift Earshot/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf $(DERIVED) Earshot.xcodeproj EarshotKit/.build
