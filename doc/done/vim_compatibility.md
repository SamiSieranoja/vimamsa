# Vim compatibility: shared bindings, operator layer, registers, `.`

Done 2026-11-18..21 (`b7d113a` conflict report, `4c5ed8b` / `e464117` text objects,
`f1535c7` shared table, `2e9fb0b` counts inside a sequence, `2f4a6bc` operator +
motion layer, registers, `.` repeat). Code: `lib/vimamsa/key_bindings_vim_core.rb`,
`lib/vimamsa/vim_operators.rb`, `lib/vimamsa/text_objects.rb`,
`lib/vimamsa/registers.rb`, `lib/vimamsa/dot_repeat.rb`, the conflict report in
`lib/vimamsa/key_bindings_report.rb`. Open steps: `doc/vim_compatibility_plan.md`.

## One table, two keymaps

The Vim bindings and their composite actions are one table, `VIM_BINDINGS`
(`key_bindings_vim_core.rb`). The `vim` keymap binds all of it
(`bind_vim_bindings`) and keeps only its own deviations in `key_bindings_vim.rb`
(`C tab`, `C enter`, browse mode, audio). The default `vimlike` keymap ends with
`bind_vim_bindings(only_free: true)`: an entry is bound only when
`vim_binding_status` finds it `:missing`, so vimlike's own bindings always win, and
new Vim bindings show up in vimlike unless they clash. What was added is in
`vma.kbd.vim_added`. Bindings only for the vim keymap (new ctrl chords) are listed
in `VIM_KEYMAP_ONLY`. Module and `custom.rb` bindings load after the table, so they
override an added entry with the same keys.

## The conflict report

`vim_binding_conflicts` loads both keymap files into separate key trees (a sandbox
loader that restores `vma.kbd`, the actions, helper methods and cursor colors) and
classifies each vim binding:
- **shared** (the same action, or code that does the same)
- **added to vimlike** (from the table)
- **missing** from vimlike
- **a conflict:** the same keys with another action, blocked by a shorter vimlike
  binding that runs at once, the keys used by vimlike as a prefix (`,`, `space`), or
  taken by a vimlike `<char>` binding

Template expansions are grouped per template. The report is
`doc/vimlike_vim_conflicts.md`, regenerated with
`VMA_UPDATE_DOC=1 ruby exe/run_tests.rb --headless vim_conflicts` (or
`./run_tests_vm.rb`, which copies it back); `tests/test_vim_conflicts.rb` fails when
it's out of date. Help ▸ "Vim keys that differ in vimlike" shows it.

## Operator + motion layer

- **Key sets and templates** (`KeyBindingTree#define_key_set`, `key_set_add`,
  `bind_template`). A binding such as `"C <op> <motion>"` expands into one tree node
  per combination; each node remembers its values (`bind_args`) and its template, so
  prefix matching, `esc` cancelling and the conflict check work unchanged. The action
  gets the values: `a.op.motion!({ op: :delete, motion: :word_next })`, plus a typed
  `<char>`. `key_set_add` binds the new combinations of every template already
  bound, so `custom.rb` can add a motion that works with every operator.
- **Counts:** a `<num>` variant before every placeholder except the first gives
  counts after the operator (`d 3 w`); they multiply with a count before it
  (`2 d 3 w` = 6). Any binding with `<num>` takes a count inside the sequence.
- **The sets** (`VIM_KEY_SETS`): operators `d c y gU gu g~ > <`; motions `h j k l w b
  e W B E 0 ^ $ gg G f t F T ' \``; text objects `i` / `a` + the object character.
  The keymaps can add to them (vimlike adds its `O` motion).
- **What a motion means** (`VIM_MOTIONS`: linewise, inclusive) belongs to the motion,
  not to its key. `vim_motion_target`, `vim_operator_motion`, `vim_operator_lines`
  and `vim_apply_operator` do the work.
- **Vim rules kept:** an exclusive motion ending in column 0, `dw` on the last word
  of a line, `cw` = `ce`, a multi-line `d$` from the indent is linewise. A doubled
  operator (`dd`, `>>`, `gUU`) with a count past the last line acts up to the last
  line; on the last line a count above 1 does nothing (fixed 2026-11-29, `7b2d8f4`).
- The plain-motion template (`VC <motion>`) is bound only where a keymap has no
  binding of its own, which added `W B E t T` to vimlike.
- **Text objects** (`text_objects.rb`): `iw aw iW aW is as ip ap`, quotes
  `" ' \``, brackets `( [ { <` with the `b` / `B` aliases, `it` / `at`. They follow
  Vim 9.1: the white space `aw` / `a"` take, linewise inner blocks, `di(` using the
  next block on the line, a count before the operator (`2di(`).

## Registers

`vma.registers` holds each register's text and whether it was copied as whole lines:
`""` (unnamed), `"0` (last copy), `"1`–`"9` (line deletes, shifted on each one), `"-`
(smaller deletes), `"a`–`"z` (`"A` appends), `"+` / `"*`, and the black hole `"_`.
`"x` selects a register for the next command (a count may come between: `"a3yy`);
vimlike also keeps its `, r x`. Every copy and delete goes through
`Clipboard#set(text, linewise:, kind:)`. Put: a named register directly; the unnamed
one and `"+` / `"*` read the system clipboard, and its text is put as lines only if
it's what the editor copied as lines (so `yy` in one buffer and `p` in another puts a
line). Replacing text (case changes) doesn't touch the registers. Insert-mode
`ctrl-r x` is in the vim keymap only. `:reg` shows the registers.

## `.` and undo of an Insert session

`vma.dot` follows the key tree's `:key_action` / `:action_handled` events. A change is
a command run from Command mode that changed the buffer, or that started Insert or
Replace mode; then everything until that mode is left belongs to it (typed text,
backspace, the leaving key). It's stored as the tree ran it, with its count and
register. `.` (`undo.repeat`) runs it again as one undo step; a count given to `.`
replaces the change's count, or repeats the typed text of an insert command. Undo,
macros and commands on files, buffers or the view aren't changes.
`cnf.undo.insert_one_step` (Settings ▸ Behavior, default off) makes an Insert session
one undo step also across pauses; off, a pause of `cnf.undo.group_threshold` seconds
starts a new step.

## Tests

Each against real Vim 9.1 (`vim -N -u NONE`, `tests/support/real_vim.rb`; skipped
without it, the test VM installs it): `tests/test_text_objects.rb` (57 cases),
`tests/test_vim_operators.rb` (vimlike), the oracle in `tests/test_vim_bindings.rb`
(the vim keymap replays each key sequence in Vim and compares the text). Plus
`tests/test_registers.rb`, `tests/test_dot_repeat.rb`, `tests/test_vim_conflicts.rb`.
