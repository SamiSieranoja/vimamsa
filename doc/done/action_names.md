# Consistent, hierarchical action names

Done 2026-11-20..21 (`7115ff8` string ids and the `a` proxy, `8da8571` duplicates,
`30eff08`..`e236da3` and `53fb148` renames, `2882944` the hierarchy in the UI, step 6
with the key bindings page work). Code: `lib/vimamsa/actions.rb`,
`lib/vimamsa/key_actions.rb`. Tests: `tests/test_action_ids.rb`,
`tests/test_key_categories.rb`.

Left: the old ids in `ACTION_ALIASES` can be dropped after two releases (TODO.md).

## Why

There were about 200 action ids, chosen ad hoc: some started with the thing
(`buf_save`), others with a verb (`close_current_buffer`) or the code's location
(`gui_file_finder`, `e_move_forward_char`, `V_join_lines`). The same action had
several names (`undo` / `edit_undo`), the words varied (next / forward, start /
beginning), and about half the key bindings ran Ruby strings instead of named
actions.

## The naming scheme

Ids are dotted paths from general to specific, like the `cnf.tab.width` settings:
`move.word.next`, `buf.save`, `sel.copy`, `case.line.upper`. `ACTION_ID_RE` checks
the form.

Dots rather than underscores: `.` is one key and `_` two, and splitting on `.` gives
the levels exactly (Move ▸ word ▸ next).

### Rules

- **The first segment is the namespace** (table below). Module and minor-mode
  actions use the module or mode id: `dictation.toggle`, `fexp.copy`.
- **The object comes before the verb or direction:** `move.word.next`,
  `move.word.prev`, `move.word.end`. Related actions sort together.
- **One-word segments**, `_` only where a segment needs two words (`vim_conflicts`).
- **Fixed words:** `next` / `prev`, `start` / `end`, `eol` for "to the end of the
  line" after an operator, `toggle` last for on/off, `buf` (never `buffer`), `sel`
  for the selection.
- **Opening a picker or panel takes no verb:** `file.finder`, `buf.switcher`.
- **No mode letters, keymap names, code layers or tool names** in ids, unless the
  tool is what the user picks (`ack.search`: ack is an external program).

### Namespaces

The namespace also gives a binding its category on the key bindings page
(`ACTION_NS_CATEGORY`, which can map a longer prefix such as `mode.visual`).

| Namespace | Contents |
|---|---|
| `app` | quit, restart, settings, custom.rb, demo files |
| `mode` | mode switches, command line |
| `move` | cursor motion inside the buffer |
| `jump` | non-local jumps: last edit, easy jump, file under cursor |
| `search` | search and replace in the buffer, action search |
| `grep` / `ack` | searching file contents: built-in / the external program |
| `edit` | delete, change, paste, join, indent, comment, increment, completion |
| `undo` | undo, redo, repeat |
| `case` | case transforms |
| `sel` | operations on the selection |
| `obj` | text objects (`obj.<op>.inner` / `.around`) |
| `kbd` | key handling (`kbd.count.digit`) |
| `buf` / `file` | the current buffer and buffer list / the file on disk |
| `panel` / `view` | side panels / columns, scrolling, colors |
| `style` | hyperplaintext styles |
| `macro`, `mark`, `lsp`, `term` | macros, bookmarks, LSP, running lines in a terminal |
| `help`, `debug` | key bindings and other help pages / debugging and tests |
| `custom` | the user's own actions in `custom.rb` |
| `<module>`, `<minor mode>` | module and minor-mode actions |

## How it works

- **The registry key is a string.** `reg_act`, `bindkey` and `exec_action` take the
  string, an `a.…` reference, or an old symbol. Every lookup goes through
  `ActionList#resolve`.
- **The `a` proxy** (`ActionRef`, based on `BasicObject`, so `a.class` or `a.send`
  are paths too): `a.move.word.next` is a reference and runs nothing, and
  `a.buf.save!` runs the action. An unknown id raises with a "did you mean". Code
  in `lib/` uses the string form, because a local variable `a` hides the method.
- **Typos fail when the binding is made:** `bindkey` rejects an unknown id, names
  the closest one (`DidYouMean::SpellChecker`) and skips the binding.
- **A path can be an action and a parent at once** (`buf.save`, `buf.save.as`).
- **Ruby-string bindings** are registered with `opt[:code]`, so a string runs as an
  action only when it's a registered id.
- **Every binding runs a named action with a description.** The former Ruby-string
  bindings became actions (184 binding lines), and a test fails for a new one. An
  action bound to a `<char>` key gets the typed character as its argument
  (`a.<id>!('<char>')`), so macros, `.` and the key log replay it.

### Old ids keep working

`ACTION_ALIASES = { old_symbol => "new.id" }`. Lookups, `bindkey` and `unbindkey`
resolve aliases, and using one logs once per id. Recorded macros are converted when
loaded (`Macro#convert_action_aliases`) and saved back with the new ids.

### The hierarchy in the UI

- `Action#path` gives the segments (it replaced the unused `:group` option).
- **Search for Actions** shows `id  description  (key)`. A query starting with
  `<namespace>.` searches only that namespace, and an old id still finds the
  renamed action.
- **Command line:** Tab after `a.` completes one level at a time
  (`ActionList#complete`).

## Tests

- Every id matches the form, and its first segment is a known namespace, module or
  minor mode.
- No two actions share code and description (catches duplicates).
- Every alias points to a registered action; `bindkey` takes all three forms; an
  unknown id names the closest one; `a.buf.save!` runs.
- A macro saved with old ids runs and is saved back with new ids.
- Every binding of every keymap has a named action with a description.
