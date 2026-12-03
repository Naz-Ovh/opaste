# opaste — Task Runner

src := "src"
bin := "opaste"
# odinfmt ships with ols; set ODINFMT to its path when it is not on PATH.
odinfmt := env("ODINFMT", "odinfmt")
# patchelf drops libm, which the Odin linker always adds; set PATCHELF when it is not on PATH.
patchelf := env("PATCHELF", "patchelf")
vet_flags := "-vet -vet-style -vet-semicolon -vet-tabs -vet-using-param -vet-nil-deref -vet-uninitialized -vet-atomic-access -disallow-do -warnings-as-errors"

# List available recipes.
default:
	@just --list

# Build the GNOME Shell module that Odin embeds in the executable.
gnome-extension:
	#!/usr/bin/env bash
	set -euo pipefail
	if [[ ! -x gnome/node_modules/.bin/rolldown || ! -x gnome/node_modules/.bin/tsc ]] ||
	   ! cmp -s gnome/package-lock.json gnome/node_modules/.opaste-package-lock; then
		npm --prefix gnome ci --ignore-scripts --no-audit --no-fund
		cp gnome/package-lock.json gnome/node_modules/.opaste-package-lock
	fi
	npm --prefix gnome run build

# Run the strict vet gate on the main package and every package below it.
check: gnome-extension
	#!/usr/bin/env bash
	set -euo pipefail
	odin check {{src}} {{vet_flags}}
	for pkg in $(find {{src}} -mindepth 2 -name '*.odin' -printf '%h\n' | sort -u); do
		odin check "$pkg" -no-entry-point {{vet_flags}}
	done

# Run every package's @(test) procedures; a leak or bad free fails the test.
test: gnome-extension
	#!/usr/bin/env bash
	set -euo pipefail
	for pkg in $(find {{src}} -name '*_test.odin' -printf '%h\n' | sort -u); do
		odin test "$pkg" -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true {{vet_flags}}
	done

# Format all Odin sources in place using odinfmt.json.
fmt:
	{{odinfmt}} -w -config:odinfmt.json {{src}}

# Build a debug binary with tracking allocator support.
build: gnome-extension
	mkdir -p build
	odin build {{src}} -out:build/{{bin}} -debug {{vet_flags}}

# Build a minimal-footprint release binary.
release: gnome-extension
	mkdir -p build
	odin build {{src}} -out:build/{{bin}} -o:size -lto:thin -min-link-libs {{vet_flags}}
	{{just_executable()}} unlink-libm build/{{bin}}

# Remove libm from a binary's library list; refuse when the binary calls libm.
unlink-libm path:
	#!/usr/bin/env bash
	set -euo pipefail
	if readelf --version-info --wide "{{path}}" | grep -q 'File: libm\.so'; then
		echo "error: {{path}} calls libm functions; remove those calls or keep libm linked" >&2
		exit 1
	fi
	{{patchelf}} --remove-needed libm.so.6 "{{path}}"

# Build and run the debug binary.
run *args: build
	./build/{{bin}} {{args}}

# Print release binary size to track footprint.
size: release
	ls -lh build/{{bin}}

# Build the release binary and copy it to ~/.local/bin.
install: release
	mkdir -p ~/.local/bin
	install -m 0755 build/{{bin}} ~/.local/bin/{{bin}}
	@echo "installed ~/.local/bin/{{bin}}; restart a running daemon to use it"

# Remove build artifacts.
clean:
	rm -rf build
