# Plan: a change log per file (undo across restarts, crash recovery)

## Today (checked 2026-11-29)

- **Autosave** (`Buffer#autosave`, `buffer.rb`) writes the whole text to
  `.<name>_vma_autosave` next to the file, at most every 5 s while there are unsaved
  edits. A big file is rewritten in full every time. The sidecar clutters the
  directory, can't be written next to a file in a read-only directory, and is skipped
  for encrypted buffers (it would hold plaintext).
- **Undo** (`@edit_history`, groups of delta arrays) lives in memory only. It's gone
  after a restart, and after a reload from disk that replaces the whole text
  (`revert_by_replace`).
- Since `3f4fcb9` and the item-4 fix, saving and autosave write on the main thread,
  through `write_file_safely` (a temp file and a rename).

## Goal

One **change log** per file, in the data dir. It replaces the autosave sidecar and is
used for:
- **undo and redo after a restart**
- **crash recovery:** unsaved edits replayed after a crash
- **outside changes:** a file changed by another program, even while the editor
  wasn't running, keeps its history. The outside change becomes one undo step.
- later: "show my changes since the last save" without running `diff`, and edit
  positions (`edit_pos_history`) remembered across restarts

Its size is capped per file, and the oldest history is dropped first, so it never has
to be emptied or compacted.

## Depends on changesets

Do this after steps 1-4 of `doc/delta_syntax_plan.md`:
- **Undo needs reversible records.** A changeset stores the text it deleted, so
  `invert` needs no document. Today a delete's text is filled into the delta after
  it runs.
- **One record per undo step.** `compose` makes an undo group one changeset, which is
  one record in the log.
- **One file format.** A log built on deltas would change format again with
  changesets.
- **The outside change** is a changeset made from a diff (base copy → disk).

## Layout

```
~/.local/share/vimamsa/history/<sha256 of the real path>/
  meta        path, anchor, limits, format version
  base        the text at the last save (zlib)
  log         records, appended
```

```
log   = [ … undo history … ] ANCHOR [ … unsaved edits … ]
base  = the text at ANCHOR
```

- **Undo** runs records backward (`invert`) from the base copy. **Recovery** runs
  records after the anchor forward from it. Neither one needs the file on disk.
- **Redo:** undo is linear, so the redo stack (records undone since the last edit)
  is stored too. A new edit after an undo drops them, as now.
- **The base copy is the text at the last save,** not the oldest state. The file on
  disk normally equals it, which makes the check below cheap. Dropping old history
  then never touches it. (A base copy at the oldest state would have to be rewritten
  every time old history is dropped.)
- **Saving** writes a new base copy and moves the anchor to the end of the log.
  Nothing is deleted. That's a second write of the same text, compressed.
- In the data dir, not next to the file: no clutter, works for read-only
  directories, and nothing appears in the user's project (or in git).

### Records

```
[len: u32][crc32: u32][payload]
payload = Marshal or JSON of { kind:, changeset:, time:, cursor: }
kind    = :edit | :anchor | :external | :undo | :redo
```

- Appended on the main thread right after the change is applied, in order with
  edits, saves and undo, so no edit can be skipped (the race of review item 4).
- Written with `write`, then flushed. `fsync` on save and at most every few seconds,
  not per key.
- When reading, the first record that's cut short or has a wrong CRC ends the log.
  That's the normal result of a crash in the middle of an append.
- **Positions count characters in the full text on disk** (closed folds expanded,
  as `content_for_disk`), not in the buffer. After a restart the fold state differs,
  so buffer positions would point to the wrong place. Changesets on a folded buffer
  are mapped to disk positions before they're logged (`map_pos` through the folds).

### The anchor

Stores what the base copy is:
- SHA-256 of the text, its length and its line count
- the file's mtime, size and inode when it was saved, for a cheap first check

## Checking the history against the file

**When:** on open, when the outside-change check runs (`check_if_modified_outside`),
and right before saving (review item 3). The mtime, size and inode are compared first.
The file is hashed only when they differ, so big files aren't read again for nothing.

| File on disk vs. history | Action |
|---|---|
| Matches the base copy, no records after the anchor | Load the undo history silently. |
| Matches, with records after the anchor | The editor stopped with unsaved edits (a crash). Offer to replay them: Load / Show diff / Discard, as the autosave prompt does today. |
| Differs, base copy is fine | Changed outside the editor. Add base → disk as one `:external` record ("External change"), which is the new anchor. History is kept, and the change can be undone. If there were unsaved edits too, ask: replay them on top (rebased onto the outside change), show a diff, or drop them. |
| Base copy missing, too big to keep, or corrupt | Drop the history, with a message. Move the old directory aside (kept for a while) instead of deleting it. |

A log for a file that no longer exists is kept until the total limit pushes it out,
so a file that comes back (`git checkout`) gets its history back if it matches.

## Limits and settings

- `cnf.history.enabled` (default on): off means no change log at all, for users who
  don't want edit history on disk. Recovery then falls back to nothing, so the
  setting's description says so.
- `cnf.history.max_kb` (per file, e.g. 1024): when the log grows past it, the
  oldest undo records are dropped. Rewrite the log without them (temp file and
  rename) in one go when it's over the limit by some margin, not once per record.
- `cnf.history.max_base_kb` (e.g. 20000): larger files keep only the anchor hash, no
  base copy. Undo still works while the file is unchanged, but an outside change
  ends the history, and crash recovery is still possible because the file on disk
  is the base.
- `cnf.history.max_total_mb` for the whole history dir: the directories used least
  recently go first.
- Test mode (`vma_test_mode?`) uses a temp history dir, as `--user-dir` does.

## Encrypted buffers

Encrypt the base copy and each record's payload with the buffer's key (AES-GCM, as
`Encrypt` already does for saving). The `meta` file holds no text. Simpler first
step: no history for encrypted buffers (today's autosave skip), then encrypted
records as a follow-up.

## Tests

- Undo after restart: edit, save, edit, "restart" (drop the buffer, reopen) → the
  undo steps are there and undo back to the original text; redo works.
- Crash recovery: records after the anchor, no save → the prompt offers them; Load
  gives the edited text.
- Outside change while closed: edit and save, change the file outside, reopen → one
  "External change" undo step; undo gives the saved text.
- A log cut in the middle of a record (crash during an append) loads up to the last
  whole record.
- A wrong CRC ends the log there.
- The size limit drops the oldest records; undo then stops at the oldest one kept.
- Folds: positions in the log are disk positions. Edit with a closed fold, restart
  with the fold open → undo still gives the right text.
- `cnf.history.enabled = false` writes nothing.
- Random edits, undo and redo (in the style of `test_random_edit`), with restarts in
  between: the text always equals what a session without restarts gives.

## Order

1. Done: a small fix for review item 4 (autosave writes on the main thread and stores
   the edit time of the text written).
2. Changesets, steps 1-4 of `doc/delta_syntax_plan.md`.
3. The log format, reader and writer (records, CRC, anchor, base copy) as a plain
   class with its own tests, not wired into the editor.
4. Crash recovery from the log. Then remove the `_vma_autosave` sidecar and its
   prompt (`check_autosave_load`); still read an existing old sidecar once, for
   users who upgrade with one on disk.
5. Undo and redo after a restart.
6. Outside changes as an `:external` undo step; the check before saving (review
   item 3) uses the anchor.
7. Limits and cleanup of the history dir.
8. Encrypted buffers.

## Open questions

- Is the base copy worth it for every save of a big file, or only every N-th save
  with records in between? (Then the anchor and the base copy separate.)
- Key by real path, so that a renamed file loses its history? Or also match by
  content hash on open, to find it under the new name?
- Payload format: Marshal is fast and compact but Ruby-only and version-sensitive;
  JSON is readable and safer to load. Leaning JSON with the text as strings.
