# Plan: the command line and other text entries through the key bindings

Forms already take their keys through the key bindings, in mode `F`
(`doc/done/demo_recording.md`): the GTK widget only shows a field `Buffer`, and a
capture-phase key controller sends every key to `match_key_conf`. So form typing
shows in the key log and can be recorded and played in demos.

Two text entries still handle their own keys:
- **The command line** (`gui_command_line.rb`, a `Gtk::Entry` with its own
  `EventControllerKey` for Tab, Up, Down, Enter, Escape).
- **The calculator module's entries** (`modules/calculator/calculator.rb`). While one
  has the focus it calls `vma.gui.notify_entry_focus(true)`, and the editor's key
  handler steps aside (`@entry_has_focus`, `entry_focused?` in `gui.rb`). The command
  line uses the same flag (`cmd_line_show` / `cmd_line_hide`).

Typing in them can't be recorded in a demo, the key log doesn't show it, and their
editing keys are GTK's, not the editor's.

## The command line: its own mode

The command line stays separate from forms (decided 2026-11-21) and gets its own mode,
using the same field machinery as forms:
- a `FormField` (the entry shows a field `Buffer`), keys captured and sent to
  `match_key_conf`
- the basic editing keys from `bind_form_field_keys(mode)`, the same as in forms
- on top: history (`up` / `down`), Tab completion (file names, action ids after
  `a.`), `enter` runs, `esc` closes, as `CommandLine` does today. Completion and
  running stay in `CommandLine`; only the key handling moves.
- The mode: a new one (e.g. `cmdline`), or the existing `M` / `:minibuffer`
  (`key_bindings_vimlike.rb`, marked "TODO: needed?"). Check what still uses `M`
  first; if nothing, reuse or remove it.
- Then the command line no longer needs `notify_entry_focus`.

## The calculator entries in form mode

Each calculator entry becomes a `FormField` in mode `F` (or a calculator minor mode
on top of it, for its own keys). When neither the command line nor the calculator
uses it, remove `notify_entry_focus`, `@entry_has_focus` and `entry_focused?`.

## Later, if at all

- **Vim-style editing in fields:** a command sub-mode of `F` (`h l w b e x d w`,
  `i a`), with `esc` going to it and a second `esc` cancelling. Then `buf` would need
  to resolve to the field's buffer while the mode is active, to reuse the normal edit
  and motion actions; that needs care (code expecting `buf.view`, highlighting,
  autosave, the buffer list).
- The Settings dialog fields and the select windows (`gui_select_window.rb`) in form
  mode, if they take text.
- Recorded demos as one shareable file (steps and start file inlined).

## Tests

- Command line: open it, type with `keys`, Tab completes, Up recalls history, Enter
  runs, Esc closes; the key log shows the typing; a recorded demo that uses `:`
  plays back to the same text.
- Calculator: typing in an entry edits its buffer; the editor's keys don't fire
  meanwhile.
- `notify_entry_focus` is gone (no references left).

## Order

1. The command line in its own mode.
2. The calculator entries; remove `notify_entry_focus`.

Run the suite in the test VM after each step (`./run_tests_vm.rb`).
