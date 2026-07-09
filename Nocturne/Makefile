APP_NAME  = Nocturne
BUILD_DIR = .build/release
APP_DIR   = build/$(APP_NAME).app
ICONSET   = build/AppIcon.iconset
ICNS      = build/AppIcon.icns
# Preferir una identidad estable (Apple Development) para que el permiso de
# Accesibilidad sobreviva a los rebuilds; si no hay, firma ad-hoc.
SIGN_ID   = $(shell security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Apple Development" | sed -E 's/.*"(.+)".*/\1/')

.PHONY: build bundle run cli install clean icon

build:
	swift build -c release

icon: $(ICNS)

$(ICNS): Scripts/MakeIcon.swift
	mkdir -p build
	swift Scripts/MakeIcon.swift $(ICONSET)
	iconutil -c icns $(ICONSET) -o $(ICNS)

bundle: build $(ICNS)
	rm -rf $(APP_DIR)
	mkdir -p $(APP_DIR)/Contents/MacOS $(APP_DIR)/Contents/Resources
	cp $(BUILD_DIR)/$(APP_NAME) $(APP_DIR)/Contents/MacOS/
	cp Resources/Info.plist $(APP_DIR)/Contents/
	cp $(ICNS) $(APP_DIR)/Contents/Resources/AppIcon.icns
	cp Resources/MenuBarIcon.png $(APP_DIR)/Contents/Resources/
	@if [ -n "$(SIGN_ID)" ]; then \
		echo "Firmando con: $(SIGN_ID)"; \
		codesign --force --deep --sign "$(SIGN_ID)" $(APP_DIR); \
	else \
		echo "Firmando ad-hoc (sin identidad de desarrollo)"; \
		codesign --force --deep --sign - $(APP_DIR); \
	fi

run: bundle
	open $(APP_DIR)

# Smoke test M1: graba 5 s y transcribe a consola (sin bundle).
cli: build
	$(BUILD_DIR)/$(APP_NAME) --cli 5

install: bundle
	rm -rf /Applications/$(APP_NAME).app
	cp -R $(APP_DIR) /Applications/

clean:
	rm -rf .build build
