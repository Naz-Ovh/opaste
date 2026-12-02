# Odin Clipboard Manager — Task Runner
# Switch `src` to "src" once application packages move under src/.

src := "."
bin := "clip"
vet_flags := "-vet -vet-style -vet-semicolon -vet-tabs -vet-using-param -vet-nil-deref -vet-uninitialized -vet-atomic-access -disallow-do -warnings-as-errors"

# List available recipes.
default:
	@just --list

# Run the mandatory strict Odin compiler vet gate.
check:
	odin check {{src}} {{vet_flags}}

# Run all unit tests across imported packages with strict vetting.
test:
	odin test {{src}} -all-packages {{vet_flags}}

# Build a debug binary with tracking allocator support.
build:
	mkdir -p build
	odin build {{src}} -out:build/{{bin}} -debug {{vet_flags}}

# Build a minimal-footprint release binary.
release:
	mkdir -p build
	odin build {{src}} -out:build/{{bin}} -o:size -lto:thin -min-link-libs {{vet_flags}}

# Build and run the debug binary.
run *args: build
	./build/{{bin}} {{args}}

# Print release binary size to track footprint.
size: release
	ls -lh build/{{bin}}

# Remove build artifacts.
clean:
	rm -rf build
