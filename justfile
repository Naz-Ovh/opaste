# opaste — Task Runner

src := "src"
bin := "opaste"
# odinfmt ships with ols; set ODINFMT to its path when it is not on PATH.
odinfmt := env("ODINFMT", "odinfmt")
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

# Format all Odin sources in place using odinfmt.json.
fmt:
	{{odinfmt}} -w -config:odinfmt.json {{src}}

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
