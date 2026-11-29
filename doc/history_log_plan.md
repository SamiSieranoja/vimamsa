# Plan: a change log per file (undo across restarts, crash recovery)

## Today (checked 2026-11-29)

- **Autosave** (`Buffer#autosave`, `buffer.rb`) writes the whole text to
  `.<name>_vma_autosave` next to the file, at most every 5 s while there are unsaved
  edits. A big file is rewritten in full every time. The sidecar clutters the
  directory, can't be written next to a file in a read-only directory, and is skipped
  for encrypted buffers (it would hold plaintext).
- **Undo** (`@edit_history`, one composed `ChangeSet` per step) lives in memory only.
  It's gone after a restart, and after a reload from disk that replaces the whole
  text (`revert_by_replace`).
- Every edit is a `ChangeSet` (`doc/done/changesets.md`): it stores the text it
  deletes, so `invert` needs no document, and `to_a` / `from_a` give a form that can
  be saved. An undo step is one changeset, so it's one record in the log.
- Saving and autosave write on the main thread, through `write_file_safely` (a temp
  file and a rename).

Steps 1–5 are done (2026-11-29): `HistoryLog` (`lib/vimamsa/history_log.rb`) and the
editor's side (`lib/vimamsa/buffer_history.rb`): every change is logged, unsaved
changes are offered after a crash, the autosave file is gone, undo and redo survive
a restart, changes made outside the editor are undo steps, and the history can be
cleared, turned off per folder and follows renames. Act next on step 6.

## Goal

One **change log** per file, in the data dir. It replaces the autosave sidecar and is
used for:
- **undo and redo after a restart**
- **crash recovery:** unsaved edits replayed after a crash
- **outside changes:** a file changed by another program, even while the editor
  wasn't running, keeps its history. The outside change becomes one undo step.
- later: "show my changes since the last save" without running `diff`, and edit
  positions (`edit_pos_history`) remembered across restarts

**History is never cleared by saving.** The log keeps every change since the file was
first logged, over any number of saves, so undo goes back past them. Its size is
limited by settings (100 KB of log per file by default, `nil` for no limit). Over the
limit, the oldest history is dropped first, so the log never has to be emptied or
compacted.

## Layout

One history file per file, **next to it**, in a hidden directory of its folder, so
copying the folder to another computer takes the history along:

```
notes/
  todo.txt
  .vimamsa/
    todo.txt.hist
```

When the folder can't be written (read-only, another user's, a full stick), or with
`cnf.history.location = :data_dir`, it goes to
`~/.local/share/vimamsa/history/<sha256 of the real path>.hist` instead
(`HistoryLog.path_for`). A symlink's history is next to its target.

```
file  = MAGIC  header  base  record  record  …  ANCHOR  record …
          the undo history ┘                   └ unsaved edits
base  = the text at the last ANCHOR
```

- **The base copy is only where replaying starts.** Any point of the history can be
  rebuilt from it: forward (records after it) or backward (undoing records before it,
  `text_at(i)`). **Undo** goes back to the first record; **recovery** replays the
  records after the last anchor. Neither one needs the file on disk.
- **Redo:** undo is linear, so the redo stack (records undone since the last edit)
  is stored too. A new edit after an undo drops it, as now.
- **The base copy is the text at the last save,** not the oldest state. The file on
  disk normally equals it, which makes the check below cheap, and dropping old
  history never touches it.
- **Between saves, records are appended.** **A save rewrites the file** (temp file
  and rename): the header, the new base copy, the records and the new anchor. That's
  a write of at most the size limit plus the compressed text, and the base copy and
  its anchor always change together, so a crash can't separate them. The size limit
  is applied there too.

### Blocks

```
[length: u32][crc32: u32][type: u8][payload]      the CRC covers type and payload
type    = header (JSON, never encrypted) | base (zlib text) | record (JSON)
header  = { "v": 1, "path": …, "salt": … }
record  = { "k": kind, "cs": changeset.to_a, "t": time, "c": cursor }
kind    = edit | undo | redo | external | anchor
```

- `undo` / `redo` carry no changeset: they pop the undo or redo stack, which the
  records before them define.
- An `anchor` record carries the saved text's SHA-256, length and line count, and the
  file's mtime, size and inode (for the cheap first check).
- Appended on the main thread right after the change is applied, in order with
  edits, saves and undo, so no edit can be skipped (the race of review item 4).
  Flushed on append, `fsync`ed on save.
- When reading, the first block that's cut short, has a wrong CRC or can't be
  decrypted ends the log. That's the normal result of a crash in the middle of an
  append.
- **Positions count characters in the full text on disk** (closed folds expanded,
  as `content_for_disk`), not in the buffer. After a restart the fold state differs,
  so buffer positions would point to the wrong place. Changesets on a folded buffer
  are mapped to disk positions before they're logged (`map_pos` through the folds).

### Next to the file: what to take care of

- **Deleted text travels with the folder.** The history holds everything ever
  deleted (a password removed from a config file). So: a "Clear history of this file"
  action, and turning history off for a folder (a `.vimamsa/nohistory` file) or for
  file patterns.
- **Git:** when the file is in a git repository, add `.vimamsa/` to
  `.git/info/exclude` (not committed) the first time a history file is written
  there, so it doesn't show in `git status` or get committed by accident.
- **Orphans:** renaming or deleting a file in the editor moves or deletes its
  history. A file removed outside leaves its history behind; a "Clean up history"
  action removes history files whose file is gone.
- **Two computers** (a synced folder edited on both before syncing): the file no
  longer matches any save in the history, so it's treated as an outside change; the
  history up to the last common save is kept.

## Checking the history against the file

**When:** on open, when the outside-change check runs (`check_if_modified_outside`),
and right before saving (review item 3). The mtime, size and inode are compared first.
The file is hashed only when they differ, so big files aren't read again for nothing.

| File on disk vs. history | Action |
|---|---|
| Matches the last save, no records after it | Load the undo history silently. |
| Matches, with records after the anchor | The editor stopped with unsaved edits (a crash). Offer to replay them: Load / Show diff / Discard, as the autosave prompt does today. |
| Matches an earlier save (`file_state` → `:older`; the file was put back with `git checkout` or a backup) | Rebuild that save's text (`text_at`) and add the step from the last saved text to it as one `:external` record, so it's in the history like any change and can be undone. Unsaved edits after the last save: ask, as for an outside change. |
| Differs from every save, base copy is fine | Changed outside the editor. Add base → disk as one `:external` record ("External change"), which is the new anchor. History is kept, and the change can be undone. If there were unsaved edits too, ask: replay them on top (rebased onto the outside change), show a diff, or drop them. |
| Base copy missing, too big to keep, or corrupt | Drop the history, with a message. Move the old history file aside (kept for a while) instead of deleting it. |

A history file whose file no longer exists stays until it's cleaned up, so a file that
comes back (`git checkout`) gets its history back if it matches.

## Limits and settings

- `cnf.history.enabled` (default on): off means no change log at all, for users who
  don't want edit history on disk. Recovery then falls back to nothing, so the
  setting's description says so.
- `cnf.history.location`: `:beside` (default: in `.vimamsa/` next to the file, the
  data dir when the folder can't be written) or `:data_dir`.
- `cnf.history.max_kb` (the records of one file): **100 by default**; `nil` keeps
  unlimited history. Applied when saving: over the limit, the history is rewritten
  in a short form to about 3/4 of it (`compact`): the newest undo steps, the whole
  redo stack, and an anchor after each kept step whose text is an earlier save (so
  an older save is still recognized). Undo then stops at the oldest step kept. Raw
  records can't simply be cut from the front: a kept `undo` would then pop the
  wrong step. The base copy doesn't count; it has its own limit below.
- `cnf.history.max_base_kb` (e.g. 20000): larger files keep only the anchor hash, no
  base copy. Undo still works while the file is unchanged, but an outside change
  ends the history, and crash recovery is still possible because the file on disk
  is the base.
- Test mode (`vma_test_mode?`) uses a temp history dir, as `--user-dir` does.

## Encrypted buffers

An encrypted file's history is encrypted with the buffer's key: the base copy and
each record with AES-256-GCM (a random nonce per block). The key comes from the
buffer's password with PBKDF2, under one salt kept in the header, derived once
(`Encrypt#key_for`): deriving it per record (600k rounds) would be far too slow. The
header holds no text. A history that this key can't read (another password, or a
plaintext history of a file that has since been encrypted) is replaced on the next
save, not extended.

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

1. Done: the history file, reader and writer (blocks, CRC, anchors, base copy, the
   size limit, encryption, the location next to the file) as a plain class with its
   own tests, not wired into the editor. `restore` gives the
   text, the saved text, the undo and redo stacks (back to the first record, over all
   saves) and the number of unsaved records; `text_at(i)` the text after any record;
   `file_state(file)` compares the file with the saves (`:same`, `:older`,
   `:changed`, `:missing`, `:unknown`), and `anchor_for(file)` names the matching
   save.
2. Done: crash recovery from the log (`buffer_history.rb`).
   - Each change is logged as it's applied. The first change of an undo group
     starts a step (an edit record), the rest join it (`"j"`), and a group whose
     changes cancel out is dropped (a `drop` record), so the log's steps are the
     editor's. Undo and redo are logged; saving adds an anchor and the base copy.
   - **Attaching:** the first change after opening checks that the log ends with the
     buffer's text; if not (no history yet, or the text changed some other way), the
     difference is logged as an outside change. `set_content`, and undoing a step
     from before the log was attached (`@history_floor`), detach it, so the next
     change checks again. The same for redoing a step undone before attaching.
   - **Folds:** with a fold closed, a change is logged as the difference in the text
     on disk (`content_for_disk` before and after). Opening or closing a fold is an
     empty step, so undo stays in step.
   - **On open** (`check_history_recovery`, also for session-restored buffers when
     first shown): unsaved changes in the history, with the file as last saved, give
     the prompt Load / Review diff / Discard. Load puts them in the buffer, modified;
     Discard logs the way back to the file as an outside change, so the discarded
     changes are still in the history.
   - In a git repository, `.vimamsa/` is added to `.git/info/exclude`.
   - If the history file can't be written, history is turned off for that buffer
     with a message, and editing goes on.
   - The `_vma_autosave` writer is removed; an old autosave file is still offered.
   - Settings (Settings ▸ Behavior): `cnf.history.enabled`, `.location`, `.max_kb`.
     No history in tests unless a test turns it on.
   - Not yet: encrypted buffers (step 6).
3. Done: undo and redo after a restart (`history_load_undo`).
   - When a file is opened and its history ends with the file's text (nothing
     unsaved, not changed outside), the history's undo and redo stacks become the
     buffer's. Undo then goes back past any number of saves, up to the size limit.
     After loading recovered changes, or discarding them, the same.
   - **Folds:** the loaded steps are in disk positions; steps made after the restart
     in buffer positions (with the folds as they were at the restart). Undoing a
     loaded step with folds closed first opens them quietly
     (`fold_expand_all_quietly`, no undo step: the text on disk doesn't change);
     redoing back up to the top of the loaded steps closes them again
     (`fold_collapse_again`), so the session's own steps redo on the text they were
     made on. A new change while they're open keeps them open.
   - Recovered changes are now loaded like `Buffer#revert` does (a replace when
     folds are involved), not always as a diff.
4. Done: outside changes.
   - **On open:** when the history ended at a save and the file is different
     (changed outside the editor, or put back to an earlier saved version), the way
     from that save to the file is logged as one outside-change step, with the file
     as the new save point, and the undo history is loaded: the outside change can be
     undone, and the history before it is kept. With unsaved changes from a crash too,
     the prompt says so and offers Keep the file (the changes stay in the history) /
     Load my changes / Review diff.
   - **Reloading while open** (`Buffer#revert`, and the "modified outside" prompt):
     the reload is an outside change, then a save point.
   - **Before saving** (review item 3): the buffer remembers the file as it last
     loaded or saved it (`@disk_state`: mtime, size, inode, SHA-256). If something
     else wrote it since (a different content; a touched file doesn't count), the save
     stops and asks: Overwrite / Reload (your changes stay in undo) / Review diff.
     Save As records the target first (the file chooser already asked). This doesn't
     need the history, and replaces the throttled check `save` ignored.
5. Done: the care items for history next to the file.
   - Edit ▸ Clear edit history of this file (`undo.history.clear`, asks first):
     deletes the history; undo starts from now.
   - A `.vimamsa/nohistory` file turns history off for the files of its folder;
     `undo.history.off_here` creates it and deletes the folder's histories.
   - `history_file_renamed(old, new)` / `history_file_deleted(path)` (module
     functions in `buffer_history.rb`) move or delete a file's history, beside the
     file or in the data dir; "Delete current file" calls the second. Moving an
     encrypted history needs no key (`HistoryLog#retarget` rewrites only the
     header). File managers should call them after moving or deleting a file.
   - `undo.history.cleanup` removes the histories of files that no longer exist, in
     the current file's folder and in the data dir.
   - `.git/info/exclude` was done in step 2.
6. Encrypted buffers in the editor (the history file already supports them).

## Decisions (step 1)

- **Payload: JSON**, the text as strings. Readable, and safe to load (Marshal can
  build arbitrary objects).
- **One history file per file, next to it** in `<folder>/.vimamsa/`, so it's
  copied along with the folder; the data dir as the fallback or by choice.
- **A save rewrites the history file** with the new base copy; between saves,
  records are appended. Revisit for big files if saving them gets slow.
- **Only a per-file limit** (`max_kb`), no total limit: the history files are
  scattered over the user's folders, and each is small.
- **A symlink's history is next to its target.** A file renamed outside the editor
  starts a new history.

## Open questions

- Find a renamed file's history by its content hash on open?
