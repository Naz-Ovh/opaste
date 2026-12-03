# Text rendering

The Linux text engine loads fontconfig, FreeType, and HarfBuzz when the popup opens. Its allocator owns the font match list, shaped glyph arrays, and glyph cache; the font libraries own their own objects.

Fontconfig sorts a sans-serif fallback list, and the engine retains every usable match. It also matches the generic emoji family and marks that font in the list. For U+1F000 through U+1FAFF and characters followed by U+FE0F, it tries the emoji font first when its charset covers the character. Other characters use the first match whose charset contains them. Faces open lazily. At most 16 faces may be open; once the cap is reached, selection considers already-open faces and falls back to the first font when none cover the rune. Combining marks, joiners, and variation selectors stay with the preceding font. ASCII control characters are replaced with spaces.

Adjacent characters in the same font form a run. HarfBuzz shapes each whole run with the surrounding line as context; runs are laid out from left to right without bidirectional reordering. FreeType renders grayscale glyphs and fixed-strike color glyphs. Color bitmaps are scaled to the requested device size before compositing.

The glyph cache is keyed by font index and glyph ID. Entries reference flat grayscale and premultiplied color pixel buffers. Changing the pixel size clears the cache and both buffers.

Measurement returns the shaped advance. Drawing uses the same advances and clips overlong lines at cluster boundaries before appending an ellipsis. The canvas applies its own pixel clip.

Unload destroys the HarfBuzz fonts and buffer, FreeType faces and library, and fontconfig objects, including the emoji match pattern, then closes the shared libraries and frees the font list and glyph cache. Fontconfig keeps one state for the whole process, so a process-wide count of engines guards `FcFini`. Only the last engine to unload calls it, which lets several engines, such as parallel tests, load and unload safely. The zero-valued engine is unloaded.
