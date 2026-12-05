.DEFAULT_GOAL := build

VERSION := 0.1.0
VERSION_BUNDLE := 1

TARGET := build/Flyt.app
TARGET_CONTENTS := $(TARGET)/Contents
RELEASE_ARGS := -c release --arch arm64 --arch x86_64

.PHONY: build
build: Packaging/Info.plist
	swift build $(RELEASE_ARGS) --product Flyt
	mkdir -p "$(TARGET_CONTENTS)/MacOS" "$(TARGET_CONTENTS)/Resources"
	install -m 755 "$$(swift build $(RELEASE_ARGS) --show-bin-path)/Flyt" "$(TARGET_CONTENTS)/MacOS/Flyt"
	cp Packaging/Info.plist "$(TARGET_CONTENTS)/Info.plist"
	xcrun --sdk macosx actool \
	    --compile "$(TARGET_CONTENTS)/Resources" \
		--platform macosx \
		--minimum-deployment-target "$$(plutil -extract LSMinimumSystemVersion raw "$(TARGET_CONTENTS)/Info.plist")" \
		Packaging/AppIcon.icon
	rm -f "$(TARGET_CONTENTS)/Resources/AppIcon.icns"
	cp -R Assets "$(TARGET_CONTENTS)/Resources/"
	codesign --force --sign - --entitlements Packaging/Flyt.entitlements "$(TARGET)"

Packaging/Info.plist: Packaging/Info.plist.tpl
	@sed -e "s/{%APP_VERSION%}/$(VERSION)/g" -e "s/{%APP_BUILD%}/$(VERSION_BUNDLE)/g" "$<" > "$@"
	@plutil -lint "$@" > /dev/null

.PHONY: publish
publish:
	@git add Makefile
	@git commit -m "chore: release ${VERSION} 🔥"
	@git tag "v${VERSION}"
	@git-cliff -o CHANGELOG.md
	@git tag -d "v${VERSION}"
	@git add CHANGELOG.md
	@git commit --amend --no-edit
	@git tag -a "v${VERSION}" -m "release v${VERSION}"
	@git push
	@git push --tags
