# Unused-code removal plan: further source size reduction

## Context

Follow-up to the deduplication refactor (`doc/done/refactor_dedup.md`). Fresh scan
(July 2026) for methods whose names appear nowhere outside their own definition —
searched across lib/, exe/, tests/, modules/, custom_example.rb, and a real-world
user config (custom.rb + settings.rb), counting references in eval'd key-binding
strings and symbols but ignoring comment-only lines.

Caveat that applies to everything below: any function is technically reachable
from the `:` command line (it evals Ruby) and from a user's `custom.rb`. "Unused"
here means: no reference anywhere in the shipped code or a real user config.

Left: tiers B–D, about 230 lines plus the optional ~390-line commented-out-code
sweep. Verify each tier with `ruby exe/run_tests.rb --headless`.

## Tier A — dead methods (done)

Done 2026-11-24 (`ccdc0f3`), about 330 lines, in `buffer.rb`, `debug.rb`, `editor.rb`,
`gui.rb`, `gui_sourceview.rb`, `key_binding_tree.rb`, `langservp.rb`, `macro.rb`
and `util.rb`. Kept after checking: `start_profiler` / `end_profiler` (dev tools,
maybe used from the `:` command line). `hpt_scan_audio` moved into the audio module.

## Tier B — delete legacy tests.rb entirely (~185 lines)

`lib/vimamsa/tests.rb` (185 lines) predates the tests/ + test_framework.rb suite:
`run_tests` / `run_edit_tests` / `EditorTests`, two hash-oracle macro tests
(`test_paste_0` is a hard `return` stub), and the LOREM_IPSUM / JABBERWOCKY constants
(referenced nowhere else). Its only entry point is the `debug.tests` action
(`key_actions.rb`) bound to `C , t r` in vimlike. Delete the file, its require in
`rbvma.rb`, the action, its alias (`run_tests` in `ACTION_ALIASES`) and the binding.
If an in-editor test runner is still wanted on that key, point it at the real suite
instead.

## Tier C — unbound actions (~40–70 lines, feature decision)

Ten registered actions are never bound to a key, not in a menu, never called from
code and not in `custom_example.rb` (checked 2026-11-29). They're still reachable
through Search for Actions (`, , s`), so deleting them removes (obscure) features, not
just dead code. Prune to taste:

`file.history.prune`, `debug.eval.buf`, `view.colors.reload`, `view.cursor.show`,
`panel.outline.refresh`, `sel.latex_itemize`, `term.line.autoclose`, `file.delete`,
`buf.backup`, `debug.buf.sha256`.

Check each proc body for helpers that become orphaned once the action is gone (then
scan again as for tier A), and drop the action's old id from `ACTION_ALIASES`.

## Tier D — commented-out code sweep (optional, ~390 lines)

Heuristic count of comment lines that look like code (assignments, method
calls, `signal_connect`, old `require`s): ~391 across lib/, concentrated in
buffer.rb (52), key_binding_tree.rb (48), key_bindings_vimlike.rb (42),
gui_sourceview.rb (38), gui.rb (27). Much of it is pre-GTK4 leftovers
(`#TODO:gtk4`) and abandoned experiments. This contradicts the repo's
"match the surrounding style" convention, so do it only as a deliberate,
per-file pass — keep comments that document intent (e.g. the guarded-binding
ordering notes), delete only mechanical dead code. Git history preserves
everything.

## Verification

- After each tier: `ruby exe/run_tests.rb --headless` (full suite).
- Tier B: verify `C , t r` is unbound (or repointed) and startup is clean with
  scheme "vim" and "notepad" too (`cnf.keybindings.scheme`).
- Final: `wc -l lib/vimamsa/*.rb` before/after; one commit per tier.
