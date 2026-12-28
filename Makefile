# Local macOS build using the installed Swift compiler and SDK.
# Recursive architecture builds and host tests share the host module output.
.NOTPARALLEL:
ARCH ?= $(shell uname -m)
BUILD := build/mac13-$(ARCH)
TARGET := -target $(ARCH)-apple-macosx13.0
APP      := dist/Chalkolate.app
CORE_SRC := $(wildcard Sources/PDFInkCore/*.swift)
APP_SRC  := $(wildcard Sources/PDFInk/*.swift)
TEST_SRC := $(wildcard Tests/PDFInkCoreTests/*.swift)
export CLANG_MODULE_CACHE_PATH := $(CURDIR)/.cache/$(ARCH)
SWIFTFLAGS ?= -O

.PHONY: all app run test clean

all: app

$(BUILD)/libPDFInkCore.a: $(CORE_SRC)
	@mkdir -p $(BUILD)
	swiftc $(TARGET) $(SWIFTFLAGS) -static -emit-library -module-name PDFInkCore \
	  -emit-module -emit-module-path $(BUILD)/PDFInkCore.swiftmodule \
	  -o $@ $(CORE_SRC)

$(BUILD)/Chalkolate: $(APP_SRC) $(BUILD)/libPDFInkCore.a
	swiftc $(TARGET) $(SWIFTFLAGS) -I $(BUILD) -o $@ $(APP_SRC) $(BUILD)/libPDFInkCore.a

$(BUILD)/PDFInkTests: $(TEST_SRC) $(BUILD)/libPDFInkCore.a
	swiftc $(TARGET) $(SWIFTFLAGS) -I $(BUILD) -o $@ $(TEST_SRC) $(BUILD)/libPDFInkCore.a

$(BUILD)/Chalkolate.icns: Resources/Chalkolate.png scripts/MakeIcon.swift
	@mkdir -p $(BUILD)
	swift scripts/MakeIcon.swift "$<" "$@"

binary: $(BUILD)/Chalkolate

.PHONY: binary universal dmg
universal:
	$(MAKE) ARCH=arm64 binary
	$(MAKE) ARCH=x86_64 binary
	lipo -create build/mac13-arm64/Chalkolate build/mac13-x86_64/Chalkolate -output build/Chalkolate

app: universal $(BUILD)/Chalkolate.icns
	@rm -rf $(APP)
	@mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	@cp build/Chalkolate $(APP)/Contents/MacOS/Chalkolate
	@cp scripts/Info.plist $(APP)/Contents/Info.plist
	@cp $(BUILD)/Chalkolate.icns $(APP)/Contents/Resources/Chalkolate.icns
	@cp LICENSE $(APP)/Contents/Resources/LICENSE.txt
	@cp -R Resources/*.lproj $(APP)/Contents/Resources/
	@codesign --force --sign - $(APP)
	@echo "Built $(APP)"

run: app
	$(APP)/Contents/MacOS/Chalkolate

test: $(BUILD)/PDFInkTests integration
	$(BUILD)/PDFInkTests

clean:
	rm -rf $(BUILD) dist

INTEGRATION_SRC := $(filter-out Sources/PDFInk/main.swift,$(APP_SRC)) Tests/ChalkTests/main.swift
$(BUILD)/ChalkTests: $(INTEGRATION_SRC) $(BUILD)/libPDFInkCore.a
	swiftc $(TARGET) $(SWIFTFLAGS) -I $(BUILD) -o $@ $(INTEGRATION_SRC) $(BUILD)/libPDFInkCore.a

.PHONY: integration
integration: $(BUILD)/ChalkTests
	$(BUILD)/ChalkTests

dmg: app
	bash scripts/dmg.sh
