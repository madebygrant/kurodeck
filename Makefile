# macOS ties the Accessibility grant to the signing identity, so an ad-hoc
# signature would lose it on every rebuild. Any stable identity works.
IDENTITY ?= Tenure Local
APP := build/Kurodeck.app
INSTALL_DIR := $(HOME)/Applications
# The `kurodeck` CLI, linked from here.
BIN_DIR ?= $(HOME)/bin
# The schema goes beside the config, so its "$schema" can be a relative path.
CONFIG_DIR := $(HOME)/Library/Application Support/kurodeck

.PHONY: app install schema icon check test clean

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp .build/release/Kurodeck $(APP)/Contents/MacOS/
	cp Resources/Info.plist $(APP)/Contents/
	cp Resources/AppIcon.icns $(APP)/Contents/Resources/
	cp -R Resources/Fonts $(APP)/Contents/Resources/
	codesign --force --sign "$(IDENTITY)" $(APP)

install: app schema
	-pkill -x Kurodeck
	rm -rf $(INSTALL_DIR)/Kurodeck.app
	cp -R $(APP) $(INSTALL_DIR)/
	mkdir -p $(BIN_DIR)
	ln -sf $(INSTALL_DIR)/Kurodeck.app/Contents/MacOS/Kurodeck $(BIN_DIR)/kurodeck
	open $(INSTALL_DIR)/Kurodeck.app

schema:
	mkdir -p "$(CONFIG_DIR)"
	cp Resources/config.schema.json "$(CONFIG_DIR)/"

# Regenerates Resources/AppIcon.icns from make-icon.swift.
icon:
	rm -rf build/AppIcon.iconset
	swift Resources/make-icon.swift build/AppIcon.iconset
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

check:
	swift run -q Kurodeck --check

# The Command Line Tools toolchain intermittently fails to find the Swift
# Testing macro plugin; loading it in-process avoids that.
TESTING_MACROS := $(shell xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib

test:
	swift test $(if $(wildcard $(TESTING_MACROS)),-Xswiftc -load-plugin-library -Xswiftc $(TESTING_MACROS))

clean:
	rm -rf .build build
