.PHONY: help setup dev check test bench samples licenses clean release install verify app core core-dev version dist publish

help:
	@echo 'make setup    Download the locked Flutter packages'
	@echo 'make dev      Run the app with hot reload, on a copy of your profile'
	@echo 'make check    Check the formatting and the Flutter code'
	@echo 'make test     Run the packaging, Rust and Flutter tests'
	@echo 'make bench    Compare cleanup prompts, e.g. ARGS="--styles clean --dry-run"'
	@echo 'make samples  Rewrite the data that the Flutter tests take from Rust'
	@echo 'make licenses Rewrite the licenses that ship with the app, after changing Rust dependencies'
	@echo 'make clean    Remove all build outputs'
	@echo 'make release  Build and verify a local Developer ID signed macOS app'
	@echo 'make install  Build, verify, replace /Applications/Offhand.app and launch'
	@echo 'make verify   Check the installed macOS signature and entitlements'
	@echo 'make version VERSION=X.Y.Z  Bump the app and Rust workspace together'
	@echo 'make dist     Build a signed and notarized Mac DMG (NOTARY_PROFILE required)'
	@echo 'make publish  Build on Windows CI and this Mac, then prepare a draft (NOTES=file, DRY_RUN=1 skips the draft)'

setup:
	cd app && flutter pub get --enforce-lockfile

dev: core-dev
	cd app && flutter run -d macos

check:
	cargo fmt --all --check
	cd app && dart format --output none --set-exit-if-changed lib test
	cd app && flutter analyze

test:
	node --test release/*.test.mjs
	cargo test --locked --workspace
	cd app && flutter test

bench:
	@cargo run --locked --quiet -p offhand-routes --example cleanup -- $(ARGS)

samples:
	cargo test --locked -p offhand-app --lib samples::generate -- --ignored --exact

licenses:
	node release/licenses.mjs

clean:
	rm -rf target
	cd app && flutter clean

version:
	node release/version.mjs

dist:
	node release/local-mac.mjs dist

publish:
	node release/publish.mjs

install: release

release install verify:
	node release/local-mac.mjs $@

app: core
	cd app && flutter build macos --release

# The app links the Rust core, so that always builds first.
core:
	cargo build --locked --release -p offhand-bridge

core-dev:
	cargo build --locked -p offhand-bridge
