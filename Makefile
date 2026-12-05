.PHONY: build

app := build/Flyt.app
contents := $(app)/Contents
release := -c release --arch arm64 --arch x86_64

build:
	swift build $(release) --product Flyt
	mkdir -p "$(contents)/MacOS" "$(contents)/Resources"
	install -m 755 "$$(swift build $(release) --show-bin-path)/Flyt" "$(contents)/MacOS/Flyt"
	cp Packaging/Info.plist "$(contents)/Info.plist"
	xcrun --sdk macosx actool --compile "$(contents)/Resources" --platform macosx \
		--minimum-deployment-target "$$(plutil -extract LSMinimumSystemVersion raw "$(contents)/Info.plist")" \
		Packaging/AppIcon.icon
	rm -f "$(contents)/Resources/AppIcon.icns"
	cp -R Assets "$(contents)/Resources/"
	codesign --force --sign - --entitlements Packaging/Flyt.entitlements "$(app)"
