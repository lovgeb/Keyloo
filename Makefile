APP_NAME := Keyloo
BUNDLE := .build/$(APP_NAME).app
SWIFT_PATHS := Sources Tests scripts Package.swift

.PHONY: all build test bundle release-archive run icon lint lint-shell lint-swift format check install-hooks clean

all: build

build:
	swift build -j 4

test:
	swift test -j 4

icon:
	swift scripts/generate-icon.swift .build/AppIcon.icns

lint-shell:
	bash -n scripts/*.sh .githooks/*
	shellcheck -S warning scripts/*.sh .githooks/*

lint-swift:
	swiftlint lint --strict
	swift format lint --strict --recursive $(SWIFT_PATHS)
	bash scripts/validate.sh format $(SWIFT_PATHS)

format:
	swift format format --in-place --recursive $(SWIFT_PATHS)

lint: lint-swift
	bash -n scripts/*.sh .githooks/*
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -S warning scripts/*.sh .githooks/*; \
	else \
		echo "Notice: shellcheck not found; install via 'brew install shellcheck' and run 'make lint-shell'."; \
	fi
	bash scripts/validate.sh plist

bundle:
	bash scripts/package-app.sh

release-archive:
	bash scripts/package-release.sh

check: lint build test bundle

install-hooks:
	chmod +x .githooks/pre-commit .githooks/pre-push
	git config core.hooksPath .githooks
	@echo "Installed git hooks from .githooks (core.hooksPath=.githooks)"

run: bundle
	open "$(BUNDLE)"

clean:
	rm -rf .build
