package platform

import "core:c"

foreign import libc "system:c"

foreign libc {
	malloc_trim :: proc "c" (pad: c.size_t) -> c.int ---
}

// Returns free heap pages to the operating system.
release_memory :: proc() {
	_ = malloc_trim(0)
}
