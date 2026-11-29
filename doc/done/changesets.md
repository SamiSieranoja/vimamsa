# Changesets as the change format

Done 2026-11-29 (`f0c8dde` the class, `a645f55` the buffer applies changesets,
`3060ae7` `map_pos`, `ba3a663` `compose`, `268865a` delta arrays removed). Code:
`lib/vimamsa/changeset.rb`; `Buffer#apply_changeset`, `#add_change`,
`#map_positions` (`buffer.rb`, `buffer_changetext.rb`). Tests:
`tests/test_changeset.rb`, `tests/test_buffer_changeset.rb`.

Not done: attributes on operations (formatting, `doc/wysiwyg_plan.md` step 4) and
`transform` (TODO.md).

## Why

Every text change used to be a delta array `[pos, INSERT|DELETE, len, text]`, one
change at one position. A replace was two deltas (two GTK updates, two LSP changes,
two undo entries), a delete's text was filled into the array after it ran, the LSP
code extended the array with line and column, and every structure holding positions
(marks, edit positions, fold anchors, the cursor) had its own shifting code.

A changeset describes one change to the whole document, which allows composing,
inverting and mapping positions with one mechanism (the approach of CodeMirror and
Quill).

## The format

A walk over the document from its start:
- `retain(n)`: keep the next `n` characters
- `delete(text)`: remove the next characters, which are `text`. `delete(n)` gives
  only the length; the text is read from the document on apply, and the changeset
  keeps it from then on.
- `insert(text)`: add `text` here

Everything after the last operation is kept (the trailing retain is implicit), so
callers never pass the document length. Positions and lengths count characters, as
`String#[]` does. Stored as a flat array of `[op, value]`; neighbors of the same
kind are merged, and at one position deletes come before inserts, so equal changes
compare equal (`==`, which also ignores a trailing retain).

```ruby
cs = ChangeSet.new.retain(6).delete("world").insert("there!")
cs.apply("hello world")            # => "hello there!"
ChangeSet.edit(pos, delete: old, insert: new)   # one edit; insert / delete / replace call it
buf.change { |c| c.retain(6).delete("world").insert("there!") }  # one change, one undo step
```

## Operations

| Method | What it does |
|---|---|
| `apply(doc)` / `apply!(doc)` | the changed text (a new String / in place). Refuses a changeset that doesn't fit: longer than the text, or a delete whose text doesn't match |
| `resolve!(doc)` | the check, plus the text of length-only deletes |
| `invert` | the undo: inserts become deletes and deletes inserts |
| `each_edit` | the edits front to back as `(pos, removed, inserted)`, each position in the text as it is after the edits before it |
| `map_pos(p, assoc: :before / :after)` | where old position `p` is after the change (below) |
| `compose(other)` | `self` turns A into B and `other` B into C; the result turns A into C. Text one inserts and the other deletes cancels out |
| `ChangeSet.compose_all(list)` | a list made one after another, composed pairwise as a balanced tree: k edits cost O(k log k) |
| `to_a` / `from_a` | an array form, for saving (only the three operation names are accepted) |
| `version` | the buffer version a changeset was built for (`buf.change` sets it); a changeset for another version is refused on its first apply |

`map_pos`: at a position where text is inserted, `:before` keeps the number (the
position then points to the start of the new text) and `:after` moves past it. A
deleted character maps to the start of what replaced it (`:before`) or to its end
(`:after`). Text replacing a deletion belongs to the deleted range, not to the
position after it.

## How the buffer uses it

- **`add_change(cs)`** is the entry point for every edit: the read-only check, the
  modified time, clearing redo, undo grouping, the buffer's final `"\n"`.
  `delete_chars(pos, len)` and `insert_chars(pos, text)` are small helpers on top:
  a position outside the text does nothing, a delete is cut at the end.
- **`apply_changeset(cs)`** resolves the changeset, maps the positions, then applies
  each edit: LSP gets one `didChange` per edit (a replace is one change), the edit
  position is noted, the text changes, then the line ends and per-line highlights.
- **Positions** (`map_positions`): marks (bookmarks too), edit positions and fold
  anchors are mapped once per changeset with `map_pos(:before)`, and the cursor when
  the edit asks for it (`update_content`). Line ends keep their own update (the treap,
  `doc/done/line_tree.md`), and so do highlights, which are columns per line until
  the next parse.
- **GTK:** the queue the view reads (`@deltas`, `handle_deltas`; the names were
  kept) holds changesets, and each one is applied with `each_edit` in one GTK user
  action.
- **Undo:** the changesets of an undo group are composed into one when the group
  closes (`new_undo_group`). Undo applies its inverse, redo applies it again, and the
  cursor goes to the first place the step changed. Edits that cancel out leave no
  undo step.
- **One change each:** `replace_range` (so the case transforms, `ctrl-a`, grep
  apply), `replace_with_char`, folding and opening a fold, reload from disk
  (`diff_changeset`; the cursor and view top move only for whole lines inserted at
  them), `update_content` (auto-format), and search and replace over the whole buffer,
  which used to replace the text with `set_content` and so lost undo and marks.

Behavior that changed on the way: a mark inside deleted text moves to where the text
was (it moved back by the whole deleted length, before the deletion); the cursor
during auto-format follows an insert just before it.

## Tests

- Property tests on random documents: undo of a change gives the start text,
  `each_edit` one at a time gives `apply`, `to_a` / `from_a` round-trips, `compose`
  equals applying in turn and is associative, and on documents of distinct
  characters `map_pos` points at each surviving character.
- Buffer: a changeset with several edits is one undo step, with the GTK view and the
  line ends in sync; marks follow edits; stale and non-matching changesets are
  refused; search and replace is one undo step and keeps marks and the cursor on
  their text; `update_content` keeps the cursor on its character.
