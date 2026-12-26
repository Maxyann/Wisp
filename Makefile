BUILD := .build
COMMON := $(filter-out Sources/Command.swift,$(wildcard Sources/*.swift)) InputMethod/Link.swift InputMethod/Review.swift InputMethod/Assistant.swift InputMethod/Panel.swift
SWIFTC := xcrun swiftc -swift-version 5 -module-cache-path $(BUILD)/module-cache
IM := $(BUILD)/WordHintIME.app
TEST_APP := $(BUILD)/WispTestEditor.app
ICONS := $(BUILD)/WordHint.icns $(BUILD)/WordHintTemplate.tiff
INPUT := InputMethod/Link.swift
INSTALL := $(HOME)/Library/Input Methods/WordHintIME.app
.PHONY: all test test-live
all: wisp ime

$(BUILD):
	mkdir -p $@

# Both names use the same executable and the same running assistant.
wisp: wordhint
	test -L $@ || ln -s wordhint $@

wordhint: $(COMMON) Sources/Command.swift | $(BUILD)
	$(SWIFTC) -O $^ -o $(BUILD)/wordhint
	mv $(BUILD)/wordhint $@

$(BUILD)/unit: $(COMMON) Tests/Unit.swift | $(BUILD)
	$(SWIFTC) $^ -o $@

$(BUILD)/fixture: Tests/Fixture.swift | $(BUILD)
	$(SWIFTC) -parse-as-library $< -o $@

$(TEST_APP)/Contents/_CodeSignature/CodeResources: $(BUILD)/fixture Tests/Fixture.plist
	mkdir -p $(TEST_APP)/Contents/MacOS
	cp Tests/Fixture.plist $(TEST_APP)/Contents/Info.plist
	cp $(BUILD)/fixture $(TEST_APP)/Contents/MacOS/WispTestEditor
	codesign --force --sign - $(TEST_APP)
	codesign --verify --strict $(TEST_APP)

$(BUILD)/chain: $(COMMON) Tests/FixtureClient.swift Tests/Samples.swift Tests/TestDisplay.swift Tests/EndToEnd.swift | $(BUILD)
	$(SWIFTC) -O $^ -o $@

$(BUILD)/im-unit: $(COMMON) Tests/IMUnit.swift Tests/ActivityTests.swift Tests/EditorTests.swift | $(BUILD)
	$(SWIFTC) $^ -o $@

test: $(BUILD)/unit $(BUILD)/im-unit
	$(BUILD)/unit
	$(BUILD)/im-unit

$(BUILD)/im-compat: $(COMMON) Tests/Compatibility.swift | $(BUILD)
	$(SWIFTC) $^ -o $@

.PHONY: test-ime-compat
test-ime-compat: $(BUILD)/im-compat
	$<

test-live: $(BUILD)/fixture $(BUILD)/chain
	$(BUILD)/chain

$(BUILD)/browser: $(COMMON) Tests/IMSource.swift Tests/FixtureClient.swift Tests/TestDisplay.swift Tests/Browser.swift | $(BUILD) $(BUILD)/fixture
	$(SWIFTC) -O $^ -o $@

.PHONY: test-browser
test-browser: $(BUILD)/browser
	$<

$(BUILD)/model: Sources/Hint.swift Sources/Pi.swift Tests/Samples.swift Tests/Model.swift | $(BUILD)
	$(SWIFTC) -O $^ -o $@

.PHONY: test-model
test-model: $(BUILD)/model
	$<

.PHONY: ime install-ime test-ime-model
ime: $(IM)/Contents/_CodeSignature/CodeResources $(BUILD)/register

$(BUILD)/WordHint.icns: InputMethod/Icons/WordHint.png | $(BUILD)
	mkdir -p $(BUILD)/WordHint.iconset
	@set -e; for n in 16 32 128 256 512; do \
		base="$(BUILD)/WordHint.iconset/icon_$${n}x$${n}"; \
		sips -Z $$n $< --out "$$base.png" >/dev/null; \
		sips -Z $$((2*n)) $< --out "$$base@2x.png" >/dev/null; \
	done
	iconutil -c icns $(BUILD)/WordHint.iconset -o $@

# Keep the w on an 18 pt square canvas at both menu bar resolutions.
$(BUILD)/WordHintTemplate.tiff: InputMethod/Icons/WordHintTemplate.png Makefile | $(BUILD)
	sips -z 18 18 $< --out $(BUILD)/WordHintTemplate.png >/dev/null
	sips -z 36 36 -s dpiWidth 144 -s dpiHeight 144 $< --out $(BUILD)/WordHintTemplate@2x.png >/dev/null
	tiffutil -cathidpicheck $(BUILD)/WordHintTemplate.png $(BUILD)/WordHintTemplate@2x.png -out $@

$(IM)/Contents/_CodeSignature/CodeResources: $(INPUT) InputMethod/Input.swift InputMethod/Info.plist $(ICONS) | $(BUILD)
	mkdir -p $(IM)/Contents/MacOS $(IM)/Contents/Resources
	cp InputMethod/Info.plist $(IM)/Contents/
	cp $(ICONS) $(IM)/Contents/Resources/
	$(SWIFTC) -O $(filter %.swift,$^) -o $(IM)/Contents/MacOS/WordHintIME
	codesign --force --sign - $(IM)
	codesign --verify --strict $(IM)

$(BUILD)/register: $(INPUT) InputMethod/Register.swift | $(BUILD)
	$(SWIFTC) $^ -o $@

install-ime: ime
	test ! -e "$(INSTALL)" || test "$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' '$(INSTALL)/Contents/Info.plist')" = org.wordhint.inputmethod.English
	ditto $(IM) "$(INSTALL)"
	codesign --verify --strict "$(INSTALL)"
	$(BUILD)/register

$(BUILD)/im-model: Sources/Hint.swift Sources/Pi.swift InputMethod/Review.swift Tests/IMModel.swift | $(BUILD)
	$(SWIFTC) -O $^ -o $@

test-ime-model: $(BUILD)/im-model
	$<

$(BUILD)/im-live: $(COMMON) Tests/IMSource.swift Tests/FixtureClient.swift Tests/TestDisplay.swift Tests/IMLive.swift | $(BUILD)
	$(SWIFTC) -O $^ -o $@

.PHONY: test-ime-live test-ime-browser test-ime-switch test-ime-recovery test-activity-live test-ime-tab
test-ime-tab: $(BUILD)/fixture $(BUILD)/im-live
	$(BUILD)/im-live --offline
	$(BUILD)/im-live --offline --web

.PHONY: test-ime-discovery
test-ime-discovery: $(TEST_APP)/Contents/_CodeSignature/CodeResources $(BUILD)/im-live
	$(BUILD)/im-live --offline --discover
	$(BUILD)/im-live --offline --discover --web
	$(BUILD)/im-live --offline --discover --imk-caret

test-activity-live: $(BUILD)/fixture $(BUILD)/im-live
	$(BUILD)/im-live --activity
	$(BUILD)/im-live --activity --web

test-ime-live: $(BUILD)/fixture $(BUILD)/im-live
	$(BUILD)/im-live
	$(BUILD)/im-live --web

test-ime-browser: $(BUILD)/browser
	$< --ime

test-ime-switch: $(BUILD)/browser
	$< --ime --switch

test-ime-recovery: $(BUILD)/fixture $(BUILD)/im-live
	$(BUILD)/im-live --drop-signals
	$(BUILD)/im-live --web --drop-signals
