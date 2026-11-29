# Line ends in a treap (`LineTree`)

Done 2026-11-21 (`96234a8`, follow-up `87139d2`). Code: `lib/vimamsa/line_tree.rb`.
Tests: `tests/test_line_tree.rb`.

## Why

`Buffer#@line_ends` was a sorted Array of the positions of every `\n`. Every edit
shifted all later entries in a Ruby loop: 0.65 ms per edit at 10k lines and 6.3 ms at
100k (a replace paid it twice). With the treap an edit costs about 0.005 ms at 100k
lines, and a lookup about 0.004 ms.

## How it works

An implicit treap with **one node per line**, in document order. Line numbers aren't
stored: a node's line number is the count of lines before it.
- `len`: characters in the line, its `\n` included
- `prio`: random; a parent's is higher than its children's (heap order)
- `cnt`, `sum`: lines and characters in the subtree

The last node is the text after the last `\n` (usually empty), so every position,
including the end of the text, belongs to a node. `size` (the number of newlines) is
the node count minus 1.

The core operations are `split` and `merge` by line count, a descent by line number
or by character position, and an O(k) `build` from a list of lengths.

### Array-compatible interface

`@line_ends` kept its name, and the tree answers the Array methods the code used,
so none of the ~75 call sites changed:

| Method | Meaning | Cost |
|---|---|---|
| `size` | number of `\n` | O(1) |
| `[i]` (negative `i` allowed) | position of the i-th `\n` | O(log n) |
| `bsearch_index` / `bsearch` | find-minimum binary search over the `\n` positions, as `Array#bsearch` | O(log n), one descent |
| `to_a`, `==` | the plain Array, for tests and checks | O(n) |

Also: `line_start(i)`, `line_len(i)`, `line_at(pos)` → `[line, column]`, `total`,
`check!` (heap order and subtree counts, for tests).

### Updates

`Buffer#update_line_ends` calls `insert(pos, text)` or `delete(pos, removed_text)`
for each edit of a changeset.
- **Insert** with k newlines: k = 0 makes the line longer (only the sums on its
  path change). k > 0 splits the line: the k new lines go in with one split, an
  O(k) build and two merges.
- **Delete** with m newlines: m = 0 makes the line shorter. m > 0 joins lines
  j … j + m into one, removing j + 1 … j + m with two splits and a merge.
- **A full rebuild** (`set_content`, `LineTree.from_string`) is O(n), without a
  regex scan.

## Tests

- Random inserts and deletes (with and without newlines, non-ASCII text) applied to
  a String and to a `LineTree`, comparing `to_a` with the String's newline positions
  after every step, plus `check!`.
- `[]` with negative indexes, `bsearch_index` and `bsearch` against the Array
  versions for every position.
- A timing test: 1000 inserts in the middle of a 100k-line buffer.

## Left

Loops over all lines (`fold.rb`'s fold search) call `[i]` per line, O(log n) each.
They could walk the tree in order if that shows up in profiles (TODO.md,
"Performance").
