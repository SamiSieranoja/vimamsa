# Code review: reuse and remaining duplication

Reviewed 2026-11-29. This is a source review and plan; no production code was changed.

The repository already had a substantial deduplication pass in
`doc/done/refactor_dedup.md`: dead copies were removed, selection and indentation
helpers were introduced, common dialog/panel builders were added, and shared Vim
bindings were extracted. The remaining opportunities are therefore mostly behavioral
duplication rather than long identical blocks.

The review used three checks:

1. search for code that manually performs work an existing helper already performs;
2. exact normalized scans of consecutive Ruby statements across `lib/vimamsa/` and
   `modules/`;
3. a call-site review of repeated GTK, module lifecycle, renderer, timer, process and
   recovery patterns.

Recommendations below are ordered by value and risk. Small coincidental repetitions
are intentionally not listed: a helper is useful only when it gives one behavior a
single owner, not merely when it reduces the line count.

## 1. Replace duplicated module activation and cleanup with the module manager

**Priority: high. Existing planned API should be used.**

Startup in `Editor#start` and live changes in
`SettingsDialog#activate_no_restart_modules` both scan a module directory, `load` its
main file, derive an init method name and invoke it inside `with_keywords`. Every module
then manually mirrors its `reg_act`, `add_keys` and menu calls with `unreg_act`,
`unbindkey` and menu removal. Dictation has the largest mirrored list; audio, TTS,
Ollama, terminal and calculator repeat the same pattern at smaller scale.

Do not create another small loader helper in `gui_settings.rb`. Implement the
`ModuleManager` and owned activation context specified in `doc/module_api_plan.md`, and
have both callers use it:

```ruby
vma.modules.activate(id)
vma.modules.deactivate(id)
```

This removes more than repeated syntax: it prevents loader drift, duplicate init,
partial activation and stale registrations. Resource-specific cleanup such as stopping
dictation workers stays explicit.

**Tests:** one activation path for startup and settings; three cycles per module; a
failed activation leaves no owned action, key, menu, hook or mode.

## 2. Generalize the two hyperplaintext inline-media scanners

**Priority: high. New helper justified.**

`hpt_scan_images` in `hyper_plain_text.rb` and `hpt_scan_audio` in
`modules/audio/audio.rb` have the same validation, tag scan, path translation, offset
adjustment, placeholder insertion and GTK-delta flush. Only the tag name and final
renderer call differ. The audio source even contains `TODO: merge code with
hpt_scan_images`.

Add one core scanner which knows only the hyperplaintext tag layout:

```ruby
def hpt_scan_embeds(buffer, kind, &render)
  # resolve each ⟦kind:path⟧ and yield absolute_path, anchor_position
end
```

Then register renderers rather than making core call optional module methods:

```ruby
hpt_scan_embeds(bf, "img")   { |path, pos| bf.add_image(path, pos) }
hpt_scan_embeds(bf, "audio") { |path, pos| bf.add_audio(path, pos) }
```

The better long-term form is the owned `:inline_renderer` provider proposed in the
module API plan. Keep path resolution and placeholder semantics in one place; keep
image/audio widget creation in their renderers.

**Tests:** missing/relative/`~`/project paths, two embeds whose first insertion shifts
the second offset, repeated scans, and disabling the audio renderer.

## 3. Add one helper for inserting a GTK child widget into a buffer

**Priority: high. New helper justified.**

`insert_calculator_in_buffer` and `insert_terminal_in_buffer` contain the same sequence:

1. capture current view, buffer and position;
2. insert U+FFFC in the Ruby buffer;
3. flush deltas to GTK;
4. replace the GTK character with a child anchor;
5. build, attach and show a widget.

`Buffer#add_image` performs a closely related anchor conversion, but is image-specific
and also changes the current buffer. Calling it would give the wrong behavior. Extract
the shared primitive instead:

```ruby
def add_child_widget(pos = self.pos)
  # create the synchronized placeholder/anchor
  widget = yield(pos, view)
  view.add_child_at_anchor(widget, anchor)
  widget.show
  { widget: widget, anchor: anchor }
end
```

Use it from calculator, terminal, image and future inline renderers. It should reject an
existing anchor, record ownership for cleanup, and define what happens when the anchor
character is deleted. Terminal-specific sizing remains in its block.

**Tests:** Ruby/GTK offsets stay aligned, multibyte text before the anchor, undo/delete,
duplicate insertion at one position and module deactivation.

## 4. Move common Vim/Vimlike initialization into the existing shared keymap file

**Priority: medium-high. Existing shared file should be used.**

`key_bindings_vim.rb` and `key_bindings_vimlike.rb` still duplicate mode creation,
default/current mode selection, cursor colors, `_insert_move`, `insert_select_move` and
`insert_move`. `key_bindings_vim_core.rb` already exists specifically for behavior the
two schemes share and already owns their common Vim bindings.

Add a `setup_vim_family_keymap` function (or a small literal plus the three motion
helpers) to that file, then call it from both schemes before adding deviations. Do not
move Notepad setup into it.

Also review the remaining identical binding rows already present in both
`VIM_BINDINGS` and Vimlike's local table (insert arrows/page keys, `f`/`F`, and basic
motions). Move a binding only when its semantics and conflict policy really are common;
some duplication is intentional because Vimlike overrides Vim behavior.

**Tests:** compare the binding/action snapshots for both schemes before and after, and
retain the conflict and mode-category suites.

## 5. Consolidate buffer column clamping

**Priority: medium-high. New private helper justified.**

The same block that detects an overlong `@cpos`, remembers it in `@larger_cpos`, and
clamps it to the current line appears in `Buffer#set_line_and_column_pos` and vertical
movement in `Buffer#move`. The subsequent restoration of the desired column exists only
in the movement path, making the invariant hard to reason about.

Introduce private helpers with intent-revealing names, for example:

```ruby
def clamp_column_to_line(line_text, remember: true)
def restore_desired_column(line_text)
```

Both callers should use the same empty-line and end-of-line rules. This is more valuable
than shortening the six exact duplicate lines: it gives cursor-column invariants one
implementation.

**Tests:** vertical movement across longer, shorter and empty lines; a requested column
past EOL; mixed UTF-8; and returning to the original longer line.

## 6. Share recovery choice and diff presentation

**Priority: medium. New narrowly scoped helper justified.**

Autosave recovery in `buffer.rb` and history recovery in `buffer_history.rb` construct
nearly identical popup forms: Load, Review diff and Delete/Discard. Both callbacks also
run a unified diff, open a scratch buffer, set its language to `diff`, and re-open the
prompt after review.

Do not unify their recovery policies: autosave staleness/deletion and edit-history
discard have different semantics. Share only the presentation:

```ruby
show_recovery_choices(title:, discard_label:, on_load:, on_diff:, on_discard:)
open_diff_text(old_text_or_path, new_text_or_path, name:)
```

The second helper should become the generic diff-view service already required for the
Git module. Prefer in-memory diff inputs for recovered plaintext so encryption work does
not create another temporary plaintext file.

**Tests:** each button calls the supplied policy once; empty diff; prompt returns after
review; temporary resources are cleaned on errors.

## 7. Use the existing `margin=` helper in Settings

**Priority: low. Existing helper should be used now.**

`gui_dialog.rb` adds `Gtk::Widget#margin=`, setting all four sides. The previous
deduplication pass adopted it in several places, but `SettingsDialog` still assigns
`margin_top`, `margin_bottom`, `margin_start` and `margin_end` to 12 individually.

Replace those four assignments with:

```ruby
grid.margin = 12
```

Do not replace deliberately asymmetric margin groups in panels or forms.

**Tests:** existing Settings dialog test/smoke coverage is sufficient.

## 8. Make GLib source cancellation a shared owned operation

**Priority: medium. New helper justified; module context should eventually own it.**

`DemoPlayer#remove_timer` and `KeyHint#remove_timer` are identical. The select window
and GUI minibuffer repeat variations of `GLib::Source.remove(id)` and clear an instance
variable. Several sites use `rescue nil`, which can hide errors unrelated to an already
removed source.

Add a small helper with explicit semantics:

```ruby
def remove_glib_source(id)
  GLib::Source.remove(id) if id
rescue GLib::Error # only the actual benign removal error, if the binding raises it
  false
end
```

Callers still clear their own variable, or use a tiny source-handle object. Once the
module activation context exists, `ctx.timer` and `ctx.idle` should return owned handles
and eliminate most manual cancellation.

Do not replace all `GLib::Idle.add` calls with the existing `run_as_idle`:
`run_as_idle` starts a new Ruby thread even when no delay is requested, while many sites
are already on a worker thread or deliberately queue directly on GTK. Instead, add an
explicit `run_on_main` helper that only schedules the callback, and implement delayed
execution separately.

**Tests:** nil id, active id, repeated removal, callback does not run after removal, and
module deactivation cancels owned sources.

## 9. Remove the duplicate default-application launcher

**Priority: low. Existing function should be reused.**

`open_url` and `open_with_default_program` in `util.rb` have identical bodies:
`system("xdg-open", url)`. Keep the semantically broader name and implement the other
as an alias or one-line delegation:

```ruby
def open_url(url) = open_with_default_program(url)
```

The real implementation should later be a platform service with error reporting, but
that is independent of this cleanup.

**Tests:** verify the delegated argument without launching an external application.

## 10. Replace `exec_cmd`'s five optional arguments with a splat

**Priority: low. Ruby already provides the abstraction.**

`exec_cmd` in `util.rb` branches six times only to call `Open3.popen2` with zero through
five arguments. Replace it with:

```ruby
def exec_cmd(bin_name, *args)
  assert_binary_exists(bin_name)
  stdin, stdout, wait = Open3.popen2(bin_name, *args)
  stdin.close
  stdout.read
ensure
  # close streams and wait/reap as appropriate
end
```

Its two live callers are `file_is_text_file` and `get_file_encoding` in the same file;
both invoke the external `file` command. Decide whether they also need stderr/status.
The current method ignores both and appears to leak responsibility for stdin and the
wait thread. Keep the helper because it is live, but make its process completion and
error behavior explicit.

**Tests:** stub or fake the `file` executable and cover success, missing binary and
nonzero exit without depending on the host's MIME database.

## 11. Add a shared text-tag lookup/create helper only when migrating decorations

**Priority: low/defer. Repetition exists, but a generic helper now would be too weak.**

Color highlighting, file-manager marks/git/info, flash highlighting and hidden HPT
markup all repeat `tag_table.lookup(name)` followed by `create_tag` and property setup.
A three-line `find_or_create_tag` would shorten code, but it would not define ownership,
property updates after theme changes, or cleanup.

Defer this until the module API's proposed `ctx.decoration` is implemented. That API
should own tags by id, update theme-derived properties and remove module decorations on
disable. Core-only callers may then use the same decoration registry.

## 12. Treat file-manager repetition as a model/UI separation, not helper extraction

**Priority: architectural/defer to graphical file manager.**

The current file manager repeatedly converts between paths, displayed lines, line
numbers, selection ranges and GTK text tags. Small helpers such as another
`selected_files` variant would preserve the root problem: file identity is encoded in
editable text.

For the planned graphical file manager, introduce typed `FileEntry` values and one
controller for selection, marking, sorting and operations. Reuse that model for tests
and let a `Gtk::ColumnView` render it. This removes whole classes of repeated parsing
rather than abstracting each one.

The Git query in the current file manager should become a file-annotation provider, not
another helper inside `FileManager`.

## Changes not recommended

- Do not combine `buf`, `bufs`, `buflist` and `vma` merely because they are one-line
  global accessors; their names are the intentional convenience API.
- Do not create a generic "build any GTK widget" function for the remaining grid/box
  setup. Existing helpers (`make_modal_window`, `build_list_tree`, `on_submit_escape`,
  `margin=` and side-panel helpers) cover the stable repeated behavior. The remaining
  layouts differ in meaningful ways.
- Do not merge autosave and edit-history recovery state machines. Share their choices
  and diff presentation, not retention and safety policy.
- Do not replace small action wrappers with metaprogramming when the wrapper supplies a
  searchable action name or documents intent.
- Do not generalize dictation's session/sink classes solely because they share method
  names. They implement a deliberate protocol with different state transitions; an
  explicit interface test is more useful than a common base class.
- Do not add a catch-all event/helper layer around every `GLib::Idle.add`. Distinguish
  immediate main-thread dispatch, delayed work, debouncing and cancellable owned tasks.

## Suggested implementation order

1. Apply the two trivial existing-helper cleanups: Settings `margin=` and the launcher
   delegation. Confirm whether `exec_cmd` is dead and remove or simplify it.
2. Extract the shared Vim-family initialization and buffer column helper, with binding
   snapshots and cursor tests.
3. Add the synchronized child-widget insertion primitive and migrate calculator,
   terminal and image insertion.
4. Add the inline embed scanner/provider and migrate images and audio.
5. Share recovery choice/diff presentation as part of the generic diff-view work.
6. Implement owned GLib sources together with the module activation context.
7. Let the module manager eliminate manual registration cleanup; do not independently
   refactor each `_disable` list immediately beforehand.
8. Replace the buffer-backed file manager through its typed model rather than spending
   effort deduplicating its line-parsing code.

Run the targeted tests after each item and the full clean-VM suite after steps 3, 4, 6
and 7. These touch GTK/Ruby buffer synchronization and asynchronous cleanup, where a
headless unit result alone is insufficient.
