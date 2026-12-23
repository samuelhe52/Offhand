.PHONY: help setup dev check test clean release install verify

help:
	@echo 'make setup    Install locked npm dependencies'
	@echo 'make dev      Run the desktop app in development'
	@echo 'make check    Build and check the production UI'
	@echo 'make test     Run packaging and Rust workspace tests'
	@echo 'make clean    Remove Rust and UI build outputs'
	@echo 'make release  Build and verify a local Developer ID signed macOS app'
	@echo 'make install  Build, verify, replace /Applications/SayIt Local.app and launch'
	@echo 'make verify   Check the installed macOS signature and entitlements'

setup:
	npm ci

dev:
	npm start

check:
	npm run build

test:
	node --test release/*.test.mjs
	cargo test --locked --workspace

clean:
	rm -rf target dist

install: release

release install verify:
	node release/local-mac.mjs $@
