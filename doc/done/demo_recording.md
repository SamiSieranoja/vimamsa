# Recording demos, and form input through the key bindings

Done 2026-11-21 (`3415ded` key names, `a38c55f` form input mode, `b5b01c9` the
recorder). Code: `lib/vimamsa/key_names.rb`, `lib/vimamsa/form_input.rb`,
`lib/vimamsa/demo_recorder.rb`, `lib/vimamsa/demo_player.rb`. Tests:
`tests/test_form_input.rb`, `tests/test_demo_recorder.rb`.

Open: the command line and the calculator entry in the same input model
(`doc/form_input_plan.md`).

## Why

Demos are step files (`keys`, `type`, `wait`, `delay`, `target`; format in the
header of `scripts/demo/demo_steps.txt`) that the player feeds to
`KeyBindingTree#match_key_conf` as if typed. Writing them by hand was slow, and forms
(`Gtk::Entry` widgets, e.g. `, r r` search and replace) handled their own keys, so
typing in them could be neither recorded nor played. The direction taken
(2026-11-21): all text input goes through the key bindings, form fields included.

## Form input mode

- **The GTK widget is the view, a `Buffer` is the model.** `FormField` shows a
  `Buffer` without a view in a `Gtk::Entry`. The widget never edits its own text:
  after each key action its text, cursor and selection are set from the buffer.
  When something else changes the widget (a middle-click paste, a drop), the
  `changed` signal copies the text into the buffer; the mouse cursor and selection
  are read before each key.
- **Keys go to the key bindings.** `FormInput` puts a capture-phase key controller
  on the form window. It translates keys with `gui_key_name` / `gui_set_modifiers`
  (`key_names.rb`, shared with the main window, so the names are the same: `ctrl-r`,
  `ctrl!`, `space`) and calls `match_key_conf`, so the widget never sees them.
- **Mode `F`** (editor scope; the mode stack comes back when the form closes), with
  the basic keys of a GTK entry: typing, `backspace`, `delete`, `left` / `right`,
  `home` / `end`, `ctrl-a` / `ctrl-c` / `ctrl-x` / `ctrl-v` (system clipboard, not
  the registers), plus `tab` / `shift-tab` between fields, `enter` submit, `esc`
  cancel. The `form.*` actions edit the current field's buffer. The field keys come
  from `bind_form_field_keys(mode)`, so another mode can reuse them.
- `PopupFormGenerator` uses it: search and replace, `Gui.confirm`, the name form of
  the recorder. The mode badge shows the mode, and the key log groups form typing
  like Insert-mode typing.
- Keys taken in the capture phase bypass GTK input methods, as in the main editor.

## The recorder

- **Recording:** Help ▸ Demos ▸ Record demo (`help.demo.record`), "● REC demo" in the
  status. Keys come from the `:key_input` event of `match_key_conf`, emitted before
  the override callback so easy jump labels are captured too. Each key has its time,
  mode, action and cursor line. A bare ctrl / alt / shift counts only when released
  alone (that's what `ctrl!` means and what the player replays). The keys of the
  stop command are dropped. Recording starts in Command mode with the cursor at the
  top, as playback does.
- **Converting to steps** (`DemoRecorder.steps`):
  - `delay`: the median gap between keys; `wait`: a pause minus the delay, capped at
    3 s
  - `type`: Insert-mode and form typing; leading spaces go in a keys line
  - each keys group gets a comment with its actions' descriptions, so the file reads
    like a hand-written one
  - an easy jump label becomes `target line N` + `keys @JUMP_LABEL@` (labels depend
    on the window size)
- **Saving:** on stop, a name form, then `<user dir>/demos/<slug>/` with `steps.txt`
  (header `title`, `file`) and the start file.
- **Playing:** `DemoPlayer.demos` is the built-in `DEMOS` plus `user_demos`, each
  with a `help.demo.user.<slug>` action. The Help ▸ Demos menu lists the recorded
  demos, Help ▸ Demos ▸ Play the last recorded demo plays the newest one, and the
  dropdown above the key log refreshes its list.

Not needed so far: `mode form` sync points in the steps (playback feeds keys
synchronously and popups open synchronously) and a `scheme` header. Undo grouping by
time (`cnf.undo.group_threshold`) can still give different undo steps when a demo
plays at another speed.

## Tests

Form input: typing, tab, enter, esc and a mouse paste reaching the field's buffer
(real key events through the form window aren't tested end to end). Recorder: the
recorded key list for fed keys and fake times, the generated steps, and record →
save through the form → play back to the same text, including `, r r` typed into the
form.
