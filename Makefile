# Xcode's External Build System target passes $(ACTION) to make.
CONFIGURATION ?= Debug
BUILT_PRODUCTS_DIR ?= $(CURDIR)/.build/$(CONFIGURATION)
PROJECT_TEMP_DIR ?= $(CURDIR)/.build/xcode
scratch = $(PROJECT_TEMP_DIR)/SwiftPM
configuration = $(if $(filter Release,$(CONFIGURATION)),release,debug)
swift_build = xcrun swift build --scratch-path "$(scratch)" -c $(configuration)

.PHONY: build clean analyze test
build:
	$(swift_build)
	mkdir -p "$(BUILT_PRODUCTS_DIR)"
	xcrun swift scripts/bundle.swift --from-bin "$$($(swift_build) --show-bin-path)" "$(BUILT_PRODUCTS_DIR)"

clean:
	xcrun swift package --scratch-path "$(scratch)" clean

analyze: build

test:
	xcrun swift test --scratch-path "$(scratch)" --no-parallel
