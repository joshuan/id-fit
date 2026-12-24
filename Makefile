DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

# What `make package` stamps into the bundle. CI passes the release tag and the
# workflow run number; a local package keeps the placeholder version.
VERSION ?= 1.0
BUILD ?= 1

# "-" is ad-hoc signing, which is all a machine without a Developer ID can do.
# CI overrides both when the signing secrets are present.
SIGN_IDENTITY ?= -
CODESIGN_FLAGS ?= --options runtime

XCODEBUILD := xcodebuild -project IdFit.xcodeproj -scheme IdFit -derivedDataPath build
SWIFT_FORMAT := xcrun swift-format

.PHONY: gen build run test skill format lint check icon package clean

gen:
	xcodegen generate

build: gen
	$(XCODEBUILD) -configuration Debug build

run: build
	open build/Build/Products/Debug/IdFit.app

# Naming the destination keeps xcodebuild from weighing up every platform it
# knows, and going without diagnostics keeps a failing run as quick as a passing
# one. A warning is an error here, so none is ever left for later.
test: gen
	$(XCODEBUILD) -destination "platform=macOS,arch=$(shell uname -m)" \
		-collect-test-diagnostics never SWIFT_TREAT_WARNINGS_AS_ERRORS=YES test

# The agents' skill compiles the app's Model and Services into a tool of its own.
skill:
	skill/scripts/test.sh

format:
	$(SWIFT_FORMAT) format --in-place --recursive --parallel Sources Tests Tools skill

# Style, and the borders between the layers (see Tools/check-layers.sh).
lint:
	$(SWIFT_FORMAT) lint --strict --recursive --parallel Sources Tests Tools skill
	Tools/check-layers.sh

# What has to pass before a push. CI runs the same.
check: lint test skill

# Regenerates the app icon; only needed when the artwork changes.
icon:
	swift Tools/make-icon.swift Sources/IdFit/Resources

# Release build, signed, ready to copy to /Applications.
package: gen
	$(XCODEBUILD) -configuration Release \
		MARKETING_VERSION=$(VERSION) CURRENT_PROJECT_VERSION=$(BUILD) build
	rm -rf dist
	mkdir -p dist
	cp -R build/Build/Products/Release/IdFit.app dist/IdFit.app
	codesign --force $(CODESIGN_FLAGS) --sign "$(SIGN_IDENTITY)" dist/IdFit.app
	# ditto, not zip: it is the only archive format Apple's notary service
	# accepts, and it keeps the signature intact.
	ditto -c -k --keepParent dist/IdFit.app dist/IdFit.zip
	@echo "packaged: dist/IdFit.app and dist/IdFit.zip ($(VERSION) build $(BUILD))"

clean:
	rm -rf build dist IdFit.xcodeproj
