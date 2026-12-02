package popup

import "../../store"
import "base:runtime"

// Packs results into pages and records the tallest page.
@(require_results)
paginate :: proc(p: ^Popup, heights: []i32, room, gap: i32) -> runtime.Allocator_Error {
	clear(&p.pages)
	start, used, tallest := 0, i32(0), i32(0)
	for i in 0 ..< len(p.results) {
		h: i32
		if i < len(heights) {
			h = heights[i]
		}
		if i > start && used + gap + h > room {
			append(&p.pages, Page{start, i - start}) or_return
			tallest = max(tallest, used)
			start, used = i, h
		} else {
			if i > start {
				used += gap
			}
			used += h
		}
	}
	append(&p.pages, Page{start, len(p.results) - start}) or_return
	p.page_height = max(tallest, used)
	p.selected = clamp(p.selected, 0, max(len(p.results) - 1, 0))
	p.page = page_of(p, p.selected)
	return nil
}

// Returns the page containing an absolute result index.
page_of :: proc(p: ^Popup, index: int) -> int {
	for page, i in p.pages {
		if index >= page.start && index < page.start + page.count {
			return i
		}
	}
	return 0
}

// Returns the handles on the current page.
visible :: proc(p: ^Popup) -> []store.Clip_Handle {
	if len(p.pages) == 0 || p.page < 0 || p.page >= len(p.pages) {
		return nil
	}
	page := p.pages[p.page]
	start := clamp(page.start, 0, len(p.results))
	return p.results[start:clamp(page.start + page.count, start, len(p.results))]
}

// Returns the number of pages, including an empty page.
page_count :: proc(p: ^Popup) -> int {return max(len(p.pages), 1)}
// Returns the selected row relative to the current page.
selected_row :: proc(p: ^Popup) -> int {
	if len(p.pages) == 0 || p.page < 0 || p.page >= len(p.pages) {
		return p.selected
	}
	return p.selected - p.pages[p.page].start
}
// Selects a page and its first row.
pick_page :: proc(p: ^Popup, page: int) -> Action {
	if len(p.pages) == 0 {
		return nil
	}
	value := clamp(page, 0, len(p.pages) - 1)
	if value == p.page {
		return nil
	}
	p.page = value
	p.selected = p.pages[value].start
	return Redraw{}
}
// Moves selection across page boundaries without wrapping.
move_selection :: proc(p: ^Popup, delta: int) -> Action {
	if len(p.results) == 0 {
		return nil
	}
	selected := clamp(p.selected + delta, 0, len(p.results) - 1)
	if selected == p.selected {
		return nil
	}
	p.selected = selected
	p.page = page_of(p, selected)
	return Redraw{}
}
// Changes page according to the scroll direction.
scroll :: proc(p: ^Popup, rows: int) -> Action {
	if rows > 0 {
		return pick_page(p, p.page + 1)
	}
	if rows < 0 {
		return pick_page(p, p.page - 1)
	}
	return nil
}
// Selects a hovered row on the current page.
hover_row :: proc(p: ^Popup, row: int) -> Action {
	if row < 0 || row >= len(visible(p)) {
		return nil
	}
	selected := p.pages[p.page].start + row
	if selected == p.selected {
		return nil
	}
	p.selected = selected
	return Redraw{}
}
// Selects and copies a row on the current page.
click_row :: proc(p: ^Popup, row: int) -> Action {
	if row < 0 || row >= len(visible(p)) {
		return nil
	}
	p.selected = p.pages[p.page].start + row
	p.focus = .List
	return Copy{p.results[p.selected]}
}
// Selects and deletes a row on the current page.
click_delete :: proc(p: ^Popup, row: int) -> Action {
	if row < 0 || row >= len(visible(p)) {
		return nil
	}
	p.selected = p.pages[p.page].start + row
	p.focus = .Delete
	return Delete{p.results[p.selected]}
}
