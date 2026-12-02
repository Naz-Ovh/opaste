# Software renderer

The caller supplies a canvas of premultiplied `0xAARRGGBB` pixels, matching Wayland `wl_shm` ARGB8888 (BGRA bytes on little-endian systems). Stride is measured in pixels. Colors and decoded RGB or RGBA image bytes are premultiplied before compositing or averaging.

Source-over and coverage use rounded division by 255 for every channel, including alpha. Image scaling uses integer area weights and averages premultiplied pixels; directions that do not shrink use nearest sampling.

Drawing is restricted to the canvas clip, which is intersected with the canvas bounds. Clear replaces pixels; drawing composites them. Fully transparent inputs are skipped and fully opaque inputs are copied directly where applicable. All buffers are caller-owned and rendering allocates no memory.
