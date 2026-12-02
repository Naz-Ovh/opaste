package store

import "base:runtime"
import "core:slice"
import "core:unicode"
import "core:unicode/utf8"

// Score for each query rune matched in a preview.
SCORE_MATCH :: 1
// Extra score when a match directly follows the previous match.
SCORE_RUN :: 4
// Extra score when a match starts a word.
SCORE_BOUNDARY :: 6
// Extra score when the first query rune matches the first preview rune.
SCORE_PREFIX :: 10

// One search hit; `recency` is the entry's index in `Store.order`.
@(private)
Filter_Hit :: struct {
	handle:  Clip_Handle,
	score:   int,
	recency: int,
}

// Returns matching handles, best first; an empty query lists pinned entries first, then by recency.
@(require_results)
filter :: proc(
	s: ^Store,
	query: string,
	allocator := context.allocator,
) -> (
	result: []Clip_Handle,
	err: runtime.Allocator_Error,
) {
	if len(query) == 0 {
		result = make([]Clip_Handle, len(s.order), allocator) or_return
		n := 0
		for h in s.order {
			if s.meta[h.idx].pinned {
				result[n] = h
				n += 1
			}
		}
		for h in s.order {
			if !s.meta[h.idx].pinned {
				result[n] = h
				n += 1
			}
		}
		return result, nil
	}

	hits := make([dynamic]Filter_Hit, 0, len(s.order), allocator) or_return
	defer delete(hits)
	for h, i in s.order {
		if score, ok := match_score(s.meta[h.idx].preview, query); ok {
			append(&hits, Filter_Hit{handle = h, score = score, recency = i}) or_return
		}
	}
	slice.sort_by(hits[:], hit_less)
	result = make([]Clip_Handle, len(hits), allocator) or_return
	for hit, i in hits {
		result[i] = hit.handle
	}
	return result, nil
}

// Orders hits by score (higher first), then by recency (newer first).
@(private)
hit_less :: proc(a, b: Filter_Hit) -> bool {
	if a.score != b.score {
		return a.score > b.score
	}
	return a.recency < b.recency
}

// Greedy case-insensitive subsequence match of `query` in `text`; `ok` is false when a rune is missing.
@(private)
match_score :: proc(text, query: string) -> (score: int, ok: bool) {
	want, want_size := utf8.decode_rune_in_string(query)
	want = unicode.to_lower(want)
	qi := 0
	prev: rune = -1
	prev_matched := false
	for r in text {
		if qi >= len(query) {
			break
		}
		if unicode.to_lower(r) == want {
			score += SCORE_MATCH
			if prev == -1 {
				score += SCORE_PREFIX
			} else if is_word_start(prev, r) {
				score += SCORE_BOUNDARY
			}
			if prev_matched {
				score += SCORE_RUN
			}
			prev_matched = true
			qi += want_size
			if qi < len(query) {
				want, want_size = utf8.decode_rune_in_string(query[qi:])
				want = unicode.to_lower(want)
			}
		} else {
			prev_matched = false
		}
		prev = r
	}
	return score, qi >= len(query)
}

// Reports whether `r` starts a word: it follows a non-alphanumeric rune or a lower-to-upper case change.
@(private)
is_word_start :: proc(prev, r: rune) -> bool {
	if !unicode.is_letter(prev) && !unicode.is_digit(prev) {
		return true
	}
	return unicode.is_lower(prev) && unicode.is_upper(r)
}
