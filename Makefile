.PHONY: help setup dev check test bench types clean release install verify

help:
	@echo 'make setup    Install locked npm dependencies'
	@echo 'make dev      Run the desktop app in development'
	@echo 'make check    Build and check the production UI'
	@echo 'make test     Run packaging and Rust workspace tests'
	@echo 'make bench    Compare cleanup prompts, e.g. ARGS="--styles clean --dry-run"'
	@echo 'make types    Rewrite the TypeScript types that come from Rust'
	@echo 'make clean    Remove Rust and UI build outputs'
	@echo 'make release  Build and verify a local Developer ID signed macOS app'
	@echo 'make install  Build, verify, replace /Applications/Offhand.app and launch'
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

bench:
	@cargo run --locked --quiet -p offhand-routes --example cleanup -- $(ARGS)

types:
	cargo test --locked -p offhand-app -p offhand-routes --lib contracts::generate -- --ignored --exact

clean:
	rm -rf target dist

install: release

release install verify:
	node release/local-mac.mjs $@
