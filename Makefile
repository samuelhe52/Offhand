NEXT = io.github.samuelhe52.offhand.next
APP = app/build/macos/Build/Products/Release/Offhand Next.app

.PHONY: help setup dev check test bench types clean release install verify core core-dev next next-dev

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
	@echo 'make next     Build, sign and open the Flutter app that will replace this one'
	@echo 'make next-dev Run the Flutter app with hot reload'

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

# The Flutter app links the Rust core, so that always builds first.
core:
	cargo build --locked --release -p offhand-bridge

core-dev:
	cargo build --locked -p offhand-bridge

next: core
	@# An open copy would only come to the front, still running the old build.
	@osascript -e 'tell application id "$(NEXT)" to if it is running then quit' 2>/dev/null || true
	@while pgrep -qx 'Offhand Next'; do sleep 0.2; done
	cd app && flutter build macos --release
	node release/local-mac.mjs sign-next
	open '$(APP)'

next-dev: core-dev
	cd app && flutter run -d macos
