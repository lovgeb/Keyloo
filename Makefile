APP_NAME := Keyloo
BUNDLE := .build/$(APP_NAME).app

.PHONY: all build test bundle run icon clean

all: build

build:
	swift build -j 4

test:
	swift test -j 4

icon:
	swift scripts/generate-icon.swift .build/AppIcon.icns

bundle:
	bash scripts/package-app.sh

run: bundle
	open "$(BUNDLE)"

clean:
	rm -rf .build
