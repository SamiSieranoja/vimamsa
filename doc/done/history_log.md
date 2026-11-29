# Edit history per file: undo across restarts, crash recovery

Done 2026-11-29 (`c04922c` `HistoryLog`, `42dc4a8` crash recovery replacing
autosave, `d213472` undo after a restart, `2c9f004` outside changes and the check
before saving, `3cae710` clearing, opting out, renames, cleanup, and step 6 for
encrypted files). Code: `lib/vimamsa/history_log.rb` (the file format),
`lib/vimamsa/buffer_history.rb` (the editor's side). Tests:
`tests/test_history_log.rb`, `tests/test_buffer_history.rb`.

Open: find a renamed file's history by its content (TODO.md).

## What it does

Every file edited gets a history file next to it, `<folder>/.vimamsa/<name>.hist`
(copied along with the folder), or in `~/.local/share/vimamsa/history/` when the
folder can't be written or with `cnf.history.location = "data_dir"`. It holds the
text at the last save and every change, so:
- **after a crash**, opening the file offers the unsaved changes (Load / Review diff
  / Discard);
- **undo and redo survive a restart**, back past any number of saves;
- **a change made outside the editor** (or the file put back to an older version)
  becomes one undo step when the file is opened, and the history before it is kept;
- **a save doesn't overwrite** a file something else wrote since it was opened or
  saved: it asks (Overwrite / Reload / Review diff).

It replaced the `_vma_autosave` file written every 5 s next to each edited file
(which was skipped for encrypted files, so they had no recovery). Saving never
clears the history; its size is limited per file (`cnf.history.max_kb`, 100 by
default, 0 for none), and the oldest steps go first.

## The history file (`HistoryLog`)

```
MAGIC, then blocks [length: u32][crc32: u32][type: u8][payload]
  header  {"v":1, "path":…, "salt":…}       never encrypted
  base    the text at the last save, zlib
  record  {"k": kind, "cs": changeset.to_a, "j": join, "t": time, "c": cursor}
          kind: edit | undo | redo | drop | external | anchor
```

- **Records are appended** between saves, one per change (flushed), so a crash loses
  nothing. Reading stops at the first block that's cut short, has a wrong CRC or
  can't be decrypted.
- **A save rewrites the file** (temp file and rename): the header, the new base copy,
  the records and an `anchor` record (the saved text's SHA-256, length, line count,
  and the file's mtime, size and inode). The base copy and its anchor always change
  together.
- **Replaying** (`restore`): the base copy is the text at the last anchor whose hash
  matches it; records after it apply forward, records before it are undone backward,
  so `text_at(i)` gives the text at any point. Undo and redo records pop the stacks
  the records before them define; `j` composes a change into the last step; `drop`
  removes a step whose changes cancelled out.
- **The size limit** applies when saving. Raw records can't be cut from the front (a
  kept `undo` would pop the wrong step), so a history over the limit is rewritten in
  a short form (`compact`): the newest undo steps, the redo stack (as edits followed
  by undos), and an anchor after each kept step whose text is an earlier save.
- **`file_state(file)`** compares a file with the saves: `:same`, `:older`,
  `:changed`, `:missing`, `:unknown`. The file is hashed only when its stat changed.
- **Encryption:** with `crypt:` (the buffer's `Encrypt`), the base copy and each
  record are sealed with AES-256-GCM, a random nonce per block, under one salt in the
  header; the key is derived once (`Encrypt#key_for`), not per record.
- **Moving** (`retarget`) rewrites only the plaintext header, so an encrypted
  history moves without the key; `rewrite_with(crypt)` writes it again with another
  key.

## The editor's side (`buffer_history.rb`)

- **Logging:** `add_change` logs each change as it's applied; the first change of an
  undo group starts a step, the rest join it, and a dropped group logs `drop`, so the
  log's steps are the editor's. Undo, redo and saves are logged.
- **Attaching:** the first change after opening checks that the log ends with the
  buffer's text; if not, the difference is logged as an outside change. Changing the
  text without the log (`set_content`, undoing a step from before attaching,
  `@history_floor`) detaches it, so the next change checks again.
- **Folds:** with a fold closed, a change is logged as the difference in the text on
  disk (`content_for_disk`); opening or closing a fold is an empty step. Loaded steps
  are in disk positions: undoing one with folds closed opens them quietly
  (`fold_expand_all_quietly`), and redoing back up closes them again
  (`fold_collapse_again`).
- **On open** (`check_history_recovery`): unsaved changes in the history give the
  recovery prompt (it also says when the file changed since); a file that differs
  from its last save is logged as an outside change; then the undo and redo stacks
  are loaded (`history_load_undo`).
- **Before saving:** the buffer remembers the file as it last loaded or saved it
  (`@disk_state`: mtime, size, inode, SHA-256); a different content since makes the
  save ask. This works without the history.
- **Next to the user's files:** in a git repository `.vimamsa/` is added to
  `.git/info/exclude`; Edit ▸ Clear edit history of this file (`undo.history.clear`);
  a `.vimamsa/nohistory` file turns history off for a folder
  (`undo.history.off_here`); `history_file_renamed` / `history_file_deleted` move or
  delete a history (file managers should call them); `undo.history.cleanup` removes
  the histories of deleted files.
- **Encrypted files** get an encrypted history, compared by the file's decrypted
  text; encrypting a file (or a new password) re-encrypts its history, keeping the
  undo history. "Review diff" isn't offered for them (it would write their text to a
  temp file).
- If the history can't be written, it's turned off for that buffer with a message.
- Settings ▸ Behavior: `cnf.history.enabled`, `.location`, `.max_kb`. Tests run with
  history off unless a test turns it on.

## Decisions

- **JSON** records (readable, and safe to load).
- **One history file per file, next to it**, so it travels with the folder; the data
  dir as the fallback or by choice. Only a per-file size limit: the files are
  scattered over the user's folders, and each is small.
- **A base copy at every save** (the file on disk normally equals it, so checking is
  cheap, and dropping old history never touches it).
- **Folding stays an undo step**, remembering its fold (`@fold_steps`): making it
  not a step would leave older steps' buffer positions wrong.
