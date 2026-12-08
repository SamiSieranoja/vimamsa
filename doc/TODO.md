# TODO

Generic list of future actions. Larger efforts get their own plan in `doc/*_plan.md`
and are linked from here.

When an item is finished, move it to **DONE**. Add a short summary of what was done and
the git ref(s), as a short commit hash or a range.

When a plan is finished, rewrite it as a record of what was built (how it works, where
the code and tests are, the decisions that matter; drop the options that weren't
taken) in `doc/done/<name>.md`, and delete the plan. Anything still open from it goes
into an item here.

## Open

### Found in the 0.1.30 release checks (2026-12-06)

From the code review of `v0.1.29..HEAD` and the release checks (demo replay,
startup time, AppImage, gem install on a blank VM). The large new modules
(graphical file manager, run buffer, dictation) were only skimmed in the review.
- **Outline panel stays "(no LSP)"** for a newly opened file: LSP servers start in
  the background and `LangSrv.get` is nil until ready, but nothing refreshes the
  panel when `init_lsp`'s `when_ready` runs (`gui_outline_panel.rb:91`;
  `lsp_print_functions` has the same gap during startup).
- **AppImage `--wait`:** the launcher starts the editor as a detached child and
  exits when the buffer closes; the AppImage runtime then unmounts the image the
  editor still runs from (later lazy loads fail). Start it through `$APPIMAGE`, or
  keep the launcher alive (`exe/vimamsa:127`).
- **`--wait` launcher runs with GC off** (`exe/vimamsa:5`; only `Editor#start`
  turns it on) while it polls the marker for as long as the message is open.
  Also `doc/code_review_report.md` items 5 and 6 (`--wait` acknowledgement and
  exit codes; launcher requests written atomically).
- **2 s startup wait when stdin is a silent pipe** and stdout isn't a terminal
  (some launchers, scripts with redirected output): `StdinInput.capture`
  `first_data_timeout` (`stdin_input.rb`, since `12b717ca`). It made the startup
  check read +40% until `perf_startup` gave the editor `/dev/null`.
- **`shift!` picker in every buffer:** a lone Shift tap in Insert mode opens it in
  code files too, and the next home-row letter inserts a mark. Limit `I shift!` to
  hyperplaintext / hidden-markup buffers, or make it opt-in (`hpt_markup.rb`).
- **Fold toggles are logged as empty undo steps** (`buffer_history.rb:122`): after
  a restart `u` seems to do nothing a few times. Don't log them, or skip empty
  steps in `history_load_undo` / `HistoryLog#stacks`.
- **`hyperplaintext.lang` refers to undefined styles:** `decimal`, `printf`
  (every start), and on GtkSourceView 5.12 (Ubuntu 24.04's) `def:title`,
  `def:hyperlink`, `def:bold`. Define them or map to existing ones.
- **Tests depend on the current directory:** run from the installed gem in an
  unrelated directory, `TestHptHiddenMarkup#test_easy_jump_labels_buttons`,
  `TestKeySequences#test_insert_selection_cleared_on_leaving_insert` and
  `TestRunBuffer#test_copy_and_paste` fail (the last two only on Wayland); from the
  gem's own dir all pass. Also: `test_run_buffer` / `test_hpt_hidden_markup` run
  only in the xvfb containers, never on the Wayland desktop.
- **Gem size:** `img/demo.gif` is 4 of the gem's 5 MB; leave `img/` out of
  `spec.files`.
- **No `--version`** option (`vimamsa --version` starts the editor).
- **Reload with closed folds clears undo:** the save-conflict dialog's Reload goes
  through `revert_by_replace` when folds are closed (`buffer.rb`, `revert`); the
  button now says so. To keep undo: open the folds quietly and reload by diff,
  which needs the session's steps (in folded positions) mapped too.
- **With closed folds every keystroke diffs the whole file** to log the change
  (`history_before_change` / `history_after_change` use `content_for_disk`):
  map the change through the fold placeholders instead.
- **Saving through a broken symlink replaces the link** with a regular file, and
  every save drops xattrs/ACLs (`write_file_safely` renames a temp file over the
  path; it follows a link only when `File.exist?`).
- **Data-dir history is left behind on a move through a symlinked folder:** the
  history name hashes `File.realpath`, but `history_file_renamed` runs after the
  move and falls back to `File.expand_path` (`buffer_history.rb`).

### Command buttons / hidden markup: follow-ups

Implemented (see DONE, `doc/terminal_buttons_plan.md` "Implementation status"). Left:
check the run view, the buttons and the command overlay by hand in the GUI; help pages
onto the hidden-markup button code; a run history interface (runs of this file /
button, diff two runs); colors in run output as hyperplaintext markup. Then move the plan to `doc/done/`.

### The command line and the calculator entries through the key bindings

Demo recording and form input mode are done (`doc/done/demo_recording.md`). The
command line and the calculator module's entries still handle their own keys, so
typing in them isn't in the key log and can't be recorded in a demo. Give the command
line its own mode on the form field machinery, put the calculator entries in form
mode, then remove `notify_entry_focus`. Plan: `doc/form_input_plan.md`.

### Run a macro on each line of a selection

There should be a way to run a recorded macro once for every line in the visual
selection (like Vim's `:'<,'>normal @q`): the cursor at the start of each line, in
order, as one undo step.

### Faster startup

Items 1 and 2 of `doc/startup_speed_plan.md` are done (red-colors loaded on first use,
no GC while starting: 3.53 s → 2.74 s in the test VM, see DONE). Left: items 3-7,
starting with loading openssl only when it is needed. They save about 0.15 s together.

### Easy jump: line-start labels in the gutter

Easy jump labels are opaque black boxes with bold red text, drawn over the first
characters of words and lines (`easy_jump.rb`, `VMAgui#overlay_draw_text`). While
they're shown, the code under them can't be read: `AA` covers `# E`, `DD` covers `def`
(seen in the easy jump demo, 2026-11-21).

- Draw the line-start labels in the gutter, next to the line numbers, so they cover
  no code.
- Word-start labels stay in the text. Possibly make them see-through, with brighter
  text.
- `DemoPlayer#jump_label` and its test look labels up by position
  (`@easy_jump_wsmarks`), so they should still work.

### More Vim bindings: missing motions and Visual modes

The operator + motion layer, registers and `.` are done
(`doc/done/vim_compatibility.md`). Next, from `doc/vim_compatibility_plan.md`:
1. **Missing motions** (step 1): `ge`, `,`, `%`, `{` / `}`, `(` / `)`, `H` / `L`,
   `?`, `#`, half-page scrolling; and count commands (`>>` with a count, `ctrl-x`,
   counts for `r`, `p`, `J`).
2. **Visual modes** (step 2): line-wise `V`, block `ctrl-v`, `o` / `gv`.

The gap list is in `doc/missing_vim_bindings.md`.

### Key bindings page: small wording fixes

The page is organized (`doc/done/key_bindings_page.md`). Left:
- `<op> <textobj>  Apply <op> to text object <char>` and `<textobj>  Select text object
  <char>` name a `<char>` that isn't in the keys; say "Apply <op> to a text object"
  (the objects are listed in the operators section).
- Counts are written two ways: `d e / d <num> e` next to `G  Go to line <count>`.
  Show `<num>` as `<count>` on the page.
- The conflict report still walks the tree itself (`kbd_leaf_bindings`) instead of
  using `KeyBindingTree#bindings`.

### AppImage on non-Ubuntu distros

The AppImage is built and released (`doc/done/appimage.md`). It runs on any distro
with glibc ≥ 2.35 (the GTK 4.22 build, default since 2026-12-01), but the editor itself still assumes Ubuntu in two places:
- **Terminal:** "Execute line in terminal" runs a hardcoded `gnome-terminal`
  (`terminal.rb`), which KDE, Xfce and most non-GNOME setups don't have. Add a
  `cnf.terminal.command` setting with auto-detection, in this order: `$TERMINAL`,
  `x-terminal-emulator` (Debian alternatives), `gnome-terminal`, `konsole`,
  `xfce4-terminal`, `kitty`, `alacritty`, `foot`, `wezterm`, `xterm`, each with its
  own "run this command" arguments.
- **Install commands on the modules page are `apt`-only.** Read `ID` / `ID_LIKE` from
  `/etc/os-release` and show the matching command; for unknown distros say "install
  X with your package manager". Package names differ (check when implementing):

  | Tool | Debian/Ubuntu | Fedora | Arch | openSUSE |
  |---|---|---|---|---|
  | clang-format | `clang-format` | `clang-tools-extra` | `clang` | `clang-tools` |
  | clangd | `clangd` | `clang-tools-extra` | `clang` | `clang-tools` |
  | ffmpeg | `ffmpeg` | `ffmpeg-free` (or RPM Fusion) | `ffmpeg` | `ffmpeg` (Packman) |
  | ack, aplay (`alsa-utils`) | same name everywhere | | | |

  Immutable distros need `toolbox` / `distrobox` or `rpm-ostree install`: show a hint
  when `/run/ostree-booted` exists. `python3 -m venv` (dictation, TTS) needs
  `python3-venv` on Debian/Ubuntu only.

Testing: a CI smoke test matrix in containers (`fedora:40`, `debian:trixie`,
`archlinux`, `opensuse/tumbleweed`, `ubuntu:24.04`; `--appimage-extract-and-run`
because containers have no FUSE), plus a `debian:bullseye` job expected to fail with
the glibc error. By hand once per release: Fedora (SELinux), a KDE desktop (desktop
integration, input methods, terminal detection), Arch.

Follow-ups from building the AppImage:
- `libgtk-4` still loads modules from the host's `gtk-4.0/4.0.0` (print backends,
  media, IM modules); check on a newer distro.
- All of GStreamer base/good is bundled (12 MB plus deps); it could be trimmed to what
  playback and dictation need.
- The gems aren't pinned (`gem install` takes the newest matching versions); use a
  lockfile for reproducible releases.
- Not tested yet: X11 session, non-US keyboard / input methods, HiDPI scaling.

### Start in insert mode (command stays the base), new buffers inherit the mode, esc toggle

Goal: easier for new users without giving up modal editing. Command mode stays the
**base** of the mode stack, so `to_previous_mode` (`key_binding_tree.rb:156`) and
Visual → command keep working. Only the mode a buffer *starts* in changes.

**Rule for a new buffer's start mode** (decided 2026-11-19):
- A new buffer starts in **the most recent of command/insert in the previous buffer**,
  i.e. the buffer that was current when the new one was created. Use the topmost
  `:command` or `:insert` in its mode stack, and skip transient modes (Visual,
  replace, minor modes) above it. Examples:
  - `[command, visual]` → command
  - `[command, insert]` → insert
  - `[command, insert, visual]` → insert (Visual entered from insert, e.g.
    shift-arrows)
  - `[command]` → command
- Read the live stack (`vma.kbd.default_mode_stack`), not the buffer's saved
  `mode_stack`. The saved copy is only updated on a buffer switch
  (`buffer_list.rb:116`) and on mode changes with buffer scope (`editor.rb:111`), so
  it can be stale.
- Start in insert → the new buffer's stack is `[command, insert]`, so esc returns to
  command as usual. Start in command → `[command]`.
- **Fallbacks:**
  - The previous buffer is a special-mode buffer (grep, bookmarks, file manager,
    buffer list: `@buf.default_mode = :grep/:bmark/:file_exp/:buf_mgr`, so its stack
    has no command/insert), or the keyboard is in an editor-scope mode
    (`get_scope == :editor`): use the mode of the most recently used *regular*
    buffer.
  - The first buffer at startup, or no regular buffer yet: the **remembered last
    mode** (see below). Only when nothing is remembered yet (first run ever, or the
    state file is missing) use `cnf.start_in_insert`. It defaults to on for new
    installs and is written as off into existing installs' `settings.rb` on first
    start after the upgrade, so current users see no change.
  - Session restore: all restored buffers get the startup mode, and the buffer that
    becomes current decides what comes next.
- **Remembered across restarts** (decided 2026-11-19): the last command/insert mode
  (the same "topmost command or insert" value the inheritance rule uses, taken from
  the last *regular* buffer) is saved and used as the start mode at the next startup.
  - Store it in the **data dir** (`get_data_path`, `editor.rb:776`), like the window
    layout. `marshal_save` / `save_var_to_file` (`editor.rb:345-364`) currently write
    to `get_dot_path` (the config dir), so either give them a data-dir variant or put
    the value into the same state file as the layout.
  - Save it in `Editor#save_state` / `shutdown` (`editor.rb:388-391`, next to
    `save_window_layout`) **and** when the command/insert value changes, so it
    survives a crash. Saving only on change keeps writes rare: one per mode toggle,
    not per key.
  - Ignore transient and special modes when saving. Leaving the editor in Visual
    mode or with the grep buffer current stores the underlying command/insert of the
    last regular buffer.
  - One global value, not per file. (Per-buffer modes for session-restored buffers
    could come later through `session.txt`.)
  - Test mode (`vma_test_mode?`) neither reads nor writes it, as with the layout. A
    corrupt or unknown value is ignored and falls back to `cnf.start_in_insert`.
- **Exempt buffers** keep their own mode: generated pages (key bindings help,
  free-bindings and vim-conflicts reports, diffs, shell-command output,
  `filelinks`) start in command, so a stray key can't edit them and `enter` still
  follows links. Special-mode buffers keep their `default_mode`. Mark them with a
  `create_new_buffer(..., start_mode: :command)` argument, or by the callers that
  set `default_mode`.
- **Switching** to an existing buffer restores its own saved mode, as now. The
  inheritance rule applies to *new* buffers only. Opening an already-open file is a
  switch, not a new buffer.
- Implementation point: `Buffer#initialize` sets `@mode_stack = [@default_mode]`
  (`buffer.rb:31-32`). Compute the start stack there (or in `create_new_buffer` /
  the open-file path) through a helper such as `vma.kbd.inherited_start_mode`, and
  apply it when the buffer becomes current.

**Esc toggles command → insert** (`cnf.esc_toggles_insert`):
- In Vim, esc in normal mode only cancels a pending command or count, and otherwise
  does nothing (at most a beep). `C esc` is unbound in vimlike and vim today.
  Vimlike already has the same toggle on a ctrl tap (`"C ctrl!" => :insert_mode`,
  `"I esc || I ctrl!" => :prev_mode`, `key_bindings_vimlike.rb:78,83`).
- **The second esc in a row does nothing**, so `esc esc` (Vim users' "make sure I'm
  in command mode") always ends in command mode. It's a deterministic rule, not a
  timeout.
- Esc with a pending count (`3 esc`) only clears the count. Esc mid-sequence
  (`, esc`) only cancels, as now (no matching child → back to root,
  `key_binding_tree.rb:592-606`).
- On in vimlike (and notepad, where it's moot). **Never in the `vim` scheme**, which
  must behave like Vim.
- The current mode must be clearly visible (cursor shape/color *and* a mode label).
  Check that the label is prominent enough once modes toggle.

**Tests:**
- The harness forces command mode before each test (`test_framework.rb:124`), so
  existing tests are unaffected.
- New tests:
  - inheritance from `[command]`, `[command, insert]`, `[command, visual]` and
    `[command, insert, visual]`
  - fallback from a special-mode buffer
  - generated pages start in command
  - switching restores the saved mode
  - `esc` toggles, `esc esc` ends in command, `3 esc` clears the count
  - Visual → esc → esc
  - in the vim scheme `esc` does nothing
  - `cnf.start_in_insert` off reproduces today's behavior
  - the remembered mode round-trips: save insert → "restart" (reload the state) →
    first buffer starts in insert. A remembered value wins over
    `cnf.start_in_insert`. A missing or corrupt file falls back to the setting.
    Visual/special modes at shutdown store the underlying command/insert.

### Help panel: the ~20 most important key bindings, shown by default for new users

A small side panel that lists the essential bindings for the **active scheme**. It
opens by default for new users and closes with a click (× button). The full list
stays on Help ▸ Show key bindings, which today is bound to `C , ; s k`. That's hard to
find, which is part of why this panel is needed.

Comments / design decisions:
- **Content is derived, not hardcoded.** Use a curated list of ~20 action symbols
  (the `BASIC_ACTIONS` list in `key_bindings_report.rb`, so the
  panel and the "Basics" section of the full page agree). Look up their keys in the
  live tree (`KeyBindingTree#act_bindings[mode][action]`, `key_binding_tree.rb:89,799`).
  That way the panel is right for vimlike, vim and notepad, and for rebinds in
  `custom.rb`. Actions with no binding in the active scheme are left out.
- List for vimlike, grouped (revised 2026-11-19):
  - **Modes**: **`ctrl` (tap: press and release alone)**, the main way to switch:
    command → insert (`"C ctrl!" => :insert_mode`), insert → command
    (`"I ctrl!"`, `:prev_mode`), visual → command (`"V ctrl!"`). Then `esc`
    command, `v` visual. (`i` is not listed: ctrl covers entering insert mode.) Show `ctrl` first and explain "tap" in the label,
    since `ctrl!` notation means nothing to new users.
  - **Moving** (command/visual): `h` `j` `k` `l` left / down / up / right, `w` next
    word, `b` previous word
  - **Files**: `ctrl-s` save, `ctrl-w` close, `, n b` new. File finding (`, f`,
    `, h`, `, b`) is left out: menus and the file panel cover it, and the full page
    lists it.
  - **Editing** (command): `u` undo, `ctrl-r` redo, `x` delete char, `d d` delete
    line, `y y` copy line, `p` paste
  - **Selection** (visual): `d` delete, `y` copy
  - **Search**: `/` find, `s` easy-jump
  - **Help**: `, , s` search actions, `, ; s k` all key bindings
  - **Quit**: `Q`

  That's about 25 keys in about 20 rows: `h j k l` is one row, `w b` one row, and
  the three `ctrl` tap directions one row.
  - `l` was bound to a Ruby string (`buf.move(FORWARD_CHAR)`), which the
    action-symbol lookup can't find. Fixed 2026-11-19 (`374cca1`): `"VC l"` now uses the existing
    `:e_move_forward_char` in vimlike and vim. All the moving keys (`h j k l w b`) are
    named actions now.

  Labels come from the action descriptions (see the "Descriptive names" item), with
  the keys shown as keycaps.
- **Mode-aware.** The top line shows the current mode in large text ("INSERT — type
  normally, esc for commands" / "COMMAND — keys run commands, i to type"). The
  group for the current mode is highlighted, and it updates on mode change. That
  makes the panel the prominent mode indicator the start-in-insert / esc-toggle
  item asks for.
- **Rows are clickable** and run the action (`call_action`). That helps new users
  and means the panel is useful even before they learn the keys. The panel must
  **not take keyboard focus** (`focusable = false` on its widgets), so typing always
  goes to the editor. The e2e tests depend on that too.
- **Placement**: a right-side panel built like the key log panel, which wraps
  `@minibuf_vpane` at the grid level, independent of the file/func panel and
  two-column nesting (`gui.rb:1264-1300`). Narrow, about 220 px, and scrollable.
  Not an overlay on the text, which would cover code. If both are open, the key log
  panel and the help panel share the right side (stack them, or let showing one
  hide the other).
- **Open by default only for new users.** Shown when there's no saved state (new
  install). Closing it saves `help_panel_closed` once, globally (not per screen
  resolution), together with the window/view layout state in the data dir
  (`save_window_layout`), and it stays closed from then on. Existing installs get it
  closed by default, using the same settings migration as `cnf.start_in_insert`.
  Option: show it again once after a major version upgrade that changes bindings.
- **Reopening** must be easy to find: Help ▸ "Show help panel", a View-menu toggle
  next to the other panels, and an action for Search for Actions. Add a vimlike
  binding in the `, ;` help prefix without modifier chords, e.g. `, ; h`; check it's
  free with Show free key bindings. The panel's footer says "Reopen: Help ▸ Show help
  panel".
- Footer link: "All key bindings…" opens the full page (`show_key_bindings`).
- Test mode (`vma_test_mode?`) never auto-opens it, like the other panels.

Tests:
- In each scheme, the panel's rows resolve to non-empty keys and descriptions. No
  raw Ruby is shown.
- Closing persists (reload the state → stays closed). A new state shows it.
- Clicking a row runs its action. Typing after a click still goes to the buffer.
- The mode header follows `esc` / `i`.

Depends on / ties in with:
- "Descriptive names for key bindings" (labels)
- "Organize the Show key bindings page" (`BASIC_ACTIONS`)
- "Start in insert mode" (mode indicator)
- the layout persistence in DONE

### Modules page and module extraction

See `doc/modules_settings_plan.md`.

### Command line: complete command names after `:!`

File names complete with Tab (see DONE). Left: complete the command name right after
`:!` from `$PATH` (`CommandLine#complete`, `gui_command_line.rb`).

### Keymap syntax that isn't Ruby code (`map` strings and keymap files)

Declare keymaps in a plain text format, one binding per line, instead of Ruby hashes:

```
# today (key_bindings_vimlike.rb)
"C z " => "mode.browse",

# keymap file
C z         mode.browse
VC l        move.char.next
C d <num> e edit.delete.word_end
```

The last token is the action id; everything before it is the mode and the keys, in
the notation used today. This depends on the dotted ids from
`doc/done/action_names.md`: an id always contains a `.`, so it can't be mistaken for
a key name.
- The same syntax works in two places:
  - **In Ruby, as a multiline string passed to `map`**, so it can sit in the scheme
    files, in modules and in `custom.rb`:

    ```ruby
    map <<~KEYS
      [motion]
      VC h  move.char.prev
      VC l  move.char.next
      C z   mode.browse
    KEYS
    ```
  - **In separate files** (optional), such as `keymaps/vimlike.keys`, or a user file in
    the config dir that is loaded after the scheme. This lets users rebind keys without
    writing Ruby. Loading a file is just `map(File.read(path))`, with the file name
    used in error messages.
- Lines starting with `#` are comments. A section line such as `[motion]` sets the
  category for the lines below it (`doc/done/key_bindings_page.md`).
- Conditions (today `I tab(vma.buf.view.autocp_active)`) become named conditions
  defined in Ruby: `I tab  edit.complete.next  when completion_open`.
- Key sets for operators and motions (`doc/done/vim_compatibility.md`) need a
  block syntax, e.g. `set op` … `end`, plus template lines like `C <op> <motion>
  operator.motion`.
- No Ruby code in the keymap syntax. The Ruby-string bindings get named actions first (the
  "Descriptive names for key bindings" item).
- The parser reports errors with file and line: an unknown action, an unknown key
  name, a mode that doesn't exist. For a `map` string, the line is the calling
  file's line plus the offset inside the string (`caller_locations`).
- Parse into the same `add_keys` / `bindkey` calls, so the tree, the conflict
  report and the tests don't change. A test checks that the `map` version of a
  scheme gives the same tree as the `add_keys` hashes it replaces.

### Git functions as a separate module

Move the git features into `modules/git/`: "Show git diff" of the current file
(`buf.diff.git`, `git_diff_buffer`) and of the whole repo (`file.diff.repo`, `git_diff_w`).
Both are in `lib/vimamsa/diff_buffer.rb` today.

Stays in core:
- the diff view: the `diffview` minor mode, `DiffLineMapper`, jump to source, and the
  unsaved-changes diff (`buf.diff`, which uses plain `diff`)
- project-root detection by a `.git` directory (`editor.rb:823`). It only looks for a
  marker and doesn't run git.

Changes needed in the module interface (checked 2026-11-20):
- **Default on.** Modules are off unless `cnf.modules.<name>.enabled` is set. Only
  `color_highlight` gets a default, hardcoded in core (`conf.rb:165`). Git diff is an
  existing feature, so add `default_enabled: true` to `_info` and drop the hardcoded
  default.
- **Menu entries anywhere.** `gui_menu.rb:57-58` hardcodes the git items under
  Actions ▸ experimental. Modules can only add items to the top-level Modules menu
  (`add_module_action`). Let a module add items to any menu path, and remove them in
  `<name>_disable`.
- **Core code that knows about git.** `Buffer#git_root` and `resolve_diff_path`, which
  runs `git rev-parse` itself, are git-specific. Replace them with a generic
  `diff_base_dir` (the directory that relative `a/` and `b/` paths in a diff are
  relative to). The module sets it when it creates the diff buffer.
- **A public diff view API.** The module has to open a diff buffer in diff view
  without copying core code. Something like `open_diff_buffer(text, name, base_dir:)`,
  which does what `create_new_buffer` + `gui_set_file_lang("diff")` + `diffview` do
  today.
- **Actions of a disabled module.** Today they give "Unknown action". Instead, say
  "enable the git module (Settings ▸ Modules)". For this, `_info` lists the module's
  action ids (`actions: ["git.diff.buf", "git.diff.repo"]`). This also lets the
  `ACTION_ALIASES` entries (`git_diff_buffer` → …) point to module actions. The alias
  test then allows an alias whose target belongs to a module.
- **Requirements.** The `git` executable, through the `requirements:` key from
  `doc/modules_settings_plan.md`. Check it with `which git`.
- **Tests.** `tests/test_diff_buffer_name.rb` calls `git_diff_buffer` directly. Add a
  test helper that loads and initializes a module for one test (`with_module(:git)`),
  so module tests don't depend on the user's settings.

Renames (with aliases): `buf.diff.git` → `git.diff.buf`, `file.diff.repo` →
`git.diff.repo`. Later candidates for the module: blame, log of the current file,
stage the current file.

### Open links in Markdown files, as with hpt `⟦…⟧` links

Enter (`handle_line_action`) on a link in a `.md` file should open it, as it does
for hyperplaintext links `⟦file⟧`. For example
`[vimlike_vim_conflicts.md](vimlike_vim_conflicts.md)` in `doc/missing_vim_bindings.md`.

Why it fails today (`Buffer#get_cur_nonwhitespace_word`, `buffer.rb:1514`):
- The word under the cursor is cut at white space, so it keeps the brackets:
  `[vimlike_vim_conflicts.md](vimlike_vim_conflicts.md)`. That's not an existing
  file, a URL, a `file:line` pointer or a `⟦…⟧` link.
- A relative path resolves against `bufs.last_dir`, not the directory of the file
  that contains the link. `hpt_check_cur_word` does use the buffer's directory.
- In `[link text](target)`, the cursor is often on the link text, which may contain
  spaces, so the target isn't in the "word" at all.

To do:
- Recognize the Markdown link forms around the cursor on the current line (not by
  white-space word):
  - `[text](target)` and `[text](target "title")`, with the cursor anywhere on it
  - `<https://…>` autolinks
  - `[text][ref]` and `[ref]` with a `[ref]: target` definition in the file
  - a bracketed file name `[name.md]` that exists next to the file, as in the
    example above
- Resolve relative targets against the file's directory, like `hpt_check_cur_word`.
- `target#anchor`: open the file and jump to the heading whose GitHub-style slug
  matches.
- Then dispatch as now: text file → open it, URL → browser, other file →
  default program (`handle_word`). Also offer it in the context menu.
- Maybe share this with `file_path_at` (`buffer.rb:1561`), which already strips
  surrounding brackets and punctuation for the hover/open-file check.
- Tests: Enter on each form in a temp `.md` file opens the right file and line.

### WYSIWYG editing: rich text with hidden markup

Bold, italic and font size shown as formatting, with the markup hidden in the file
and shown only on request ("Show markup"). The buffer holds only the visible text,
the formatting is a separate span model mirrored to GtkTextView tags, and the hpt
markers are the file format. Plan: `doc/wysiwyg_plan.md`.

### Dictation code review: follow-ups

Open questions left from building it (`doc/done/dictation_code_review.md`): reviewer
name/date in the comment (`# COMMENT(2026-11-24): …`), comment above vs. at the end of
the selection, and a view that lists all `COMMENT:` lines in the project (grep) to go
through later.
Track the comment target with a line mark instead of re-finding the line by its text.

### Changesets: `transform`

Every edit is a `ChangeSet` (`doc/done/changesets.md`). Not done yet:
`a.transform(b)`, which rewrites `b`, made against the same text as `a`, so that it
applies after `a` with the same intent (if `a` inserts at 2 and `b` deletes at 8, `b′`
deletes at 8 + the inserted length). Needed for multiple cursors, and for changes
computed against an older text: LSP edits that arrive after more typing, unsaved edits
replayed over an outside change (`doc/done/history_log.md`). Property test:
`apply(b′, apply(a, doc)) == apply(a′, apply(b, doc))`. Attributes on operations are
part of the WYSIWYG item.

### Performance: line ends and UTF-8 indexing in large files

Measured 2026-11-21 in plain Ruby 3.4, ~55-character lines (`scan_indexes`,
`get_line_end` and the line ends are fixed, see DONE). Still open:
- Line ends are a treap now (`LineTree`, see DONE). Follow-up: loops over all lines
  (`fold.rb`'s fold search) call `[i]` per line, which is O(log n) each. Walk the
  tree in order there if it shows up in profiles.
- **UTF-8 character indexing.** Ruby strings have no character index. Once a buffer
  contains one non-ASCII character, every `self[pos]`, `insert` and `slice!` scans from
  the start. That's 0.5 ms each at 5.5 MB, versus 0.002 ms for ASCII-only text. Motions
  and syntax checks make many such calls per keystroke.
  - First profile typing and moving around in a large non-ASCII file in the real editor
    (`perf`, or `ruby-prof`) to see whether this dominates.
  - If it does, the options are:
    - a checkpoint index: character → byte offset every ~4 KB, updated through a
      Fenwick tree, used for `byteslice` access
    - a rope: a balanced tree of chunks with character counts per node. This changes
      the `Buffer < String` model, so it's a last resort.
- The GTK side needs nothing: `GtkTextBuffer` is already a B-tree.

### Replace complicated shell scripts with Ruby scripts

The longer scripts have outgrown bash: env-var parsing, error handling, quoting,
retries and many steps. Port them to Ruby. Ruby is already the project language,
so testing and sharing helpers between scripts gets easier.

Candidates (lines as of 2026-11-20):
- `vm_guest_run.sh` (120): guest side; provisioning, gem build, test run
- `scripts/appimage/build_in_container.sh` (192): the AppImage build

Keep as shell:
- small wrappers: `run_e2e_vm.sh`, `scripts/appimage/build.sh`,
  `scripts/appimage/smoke_test.sh`, `install.sh`, `docker_cmd.sh`

Constraints:
- **Bootstrap without Ruby.** A clean VM (the `clean` snapshot) has no Ruby, and
  `vm_guest_run.sh` is what installs it (`apt-get install ruby ruby-dev …`). So
  keep a few lines of shell that install Ruby if it's missing and then `exec`
  the `.rb` script.
- Same for the AppImage container: the Dockerfile installs no system Ruby, and the
  script builds the bundled Ruby itself. Either add `ruby` to the Dockerfile for the
  build script only (it must not leak into the AppDir), or keep the steps before
  the Ruby build in shell.
- Use only the standard library (`open3`, `fileutils`, `optparse`); no gems,
  because they aren't installed yet when the script runs.
- Keep the same interface: env vars (`VM_NAME`, `VM_USER`, `VM_PASS`, `VM_DISPLAY`,
  `FORCE_PROVISION`, `VMA_TEST_ARGS`, `VMA_REF`, `RUBY_VERSION`), the arguments, and the exit codes
  (the suite's 0/1, 2 for missing variables). Never print `VM_PASS`.
- Shared helpers (run a command and echo `>>` steps, fail with a message) go in
  `scripts/lib/`.
- Update the references in `CLAUDE.md`, `doc/vm_snapshots_plan.md` and
  `doc/done/appimage.md`.
- Check each port with a full VM run (`run_tests_vm.rb`) or an AppImage build plus its smoke test.

### Edit history: find a renamed file's history

A file renamed or moved outside the editor starts a new history (the history is next
to the old name, or keyed by the old path in the data dir). On open, a file with no
history could look for one whose last save has the same SHA-256 (the folder's
`.vimamsa/`, and the data dir) and take it over (`HistoryLog#retarget`).
`doc/done/history_log.md`.

### Remove unused code: legacy tests.rb, unbound actions

Tier A is done. Left: delete the legacy in-editor test runner `tests.rb` (tier B), prune
ten registered actions that nothing binds or calls (tier C, a feature decision), and
optionally sweep commented-out code (tier D). Plan: `doc/unused_code_plan.md`.

### Registries for definitions modules and custom.rb can change

Not started. Tables such as `KEY_CATEGORIES`, `SETTINGS_DEFS` and the context menu items
are constants, so a module can't add to them and `custom.rb` can't change them; each
module also undoes its additions by hand in `<name>_disable`. A `Registry` with owners
would do both. Plan: `doc/registries_plan.md`.

### Resettable test VM

Not started. The test VM is provisioned once and keeps every run's leftovers, so "does
it install and run on a fresh Ubuntu?" isn't tested any more. VirtualBox snapshots
(`clean`, `provisioned`) and a `VM_RESET` mode in `run_tests_vm.rb` fix that, and give
clean-system AppImage runs. Plan: `doc/vm_snapshots_plan.md`.

### Calculation notebook (modules/notebook): follow-ups

- **Long calculations freeze the editor**: cells are evaluated on the main loop.
  Run them in a thread (results applied with `GLib::Idle.add`), with a way to stop one.
- **The real-engine test skips in the containers and the VM**: they have Ruby 3.2
  (rocktave needs 3.4 for Prism) and no rocktave or numo-narray. `test_rocktave`
  runs with `ROCKTAVE_DIR` set where both are present.
- **AppImage / gem**: rocktave isn't bundled; the module finds it only through
  `require "rcalc"` or `cnf.notebook.rocktave_dir`.
- Possible: a file type for notebooks (Ruby highlighting, results dimmed), a
  `def` shows `:f` as in the rcalc command line (hide it?), plots.

## DONE

Format: `- **Item title** (2026-MM-DD, `abc1234`[..`def5678`]): one or two lines on what was changed.`

- **Module help pages** (2026-12-08, `c79754d`): `modules/<name>/help.txt` for every
  module (setup, keys, settings), readable before the module is enabled: Help ▸ Modules,
  `⟦help:module/<name>⟧`, and a Help button per module in Settings ▸ Preferences ▸ Modules.
- **Calculation notebook module** (2026-12-08, `4da7392`): `modules/notebook`, Jupyter-style
  cells (blocks between blank lines) evaluated with rocktave, results as `#> ` lines;
  a session per buffer; `, x x` / `, x a` / `, x c` / `, x r`. No core changes.
- **Visual mode `o`** (2026-12-08, `9752050`): cursor to the other end of the selection.
- **0.1.30 review fixes** (2026-12-06, `4c61008`): a history append after a crash
  cuts off the broken block first (later records were never read); `x` on a hidden
  mark at the buffer start deletes the first visible char, not the mark; a
  redirected stdin file is read only without a file argument; Reload says it
  clears undo when folds are closed.
- **0.1.30 release fixes** (2026-12-06, `64714c0`..`718033d`): README installs from
  source without `--local`; "Always" on a `⟦sh:…⟧` button trusts that one command,
  not the whole file; reloads, recovery and auto-format skip the hidden-markup
  delete adjustments (a reload could change the text), and an empty mark pair is
  removed only at the delete; file managers move/delete a file's (or folder's) edit
  history with it. Release checks: `perf_startup` with stdin `/dev/null`,
  `VMA_CLONE_DEPTH`.
- **`shift!` picker labels are letters** (2026-12-06, `ea8f6b4`): home row first, as
  easy jump.
- **Hidden markup remembered per file, terminal copy/paste** (2026-12-06, `bd203ae`..`e69007b`):
  each file reopens in its last `, /` mode (`hpt_hidden.json`); the toggle moved from
  `, t m` to `, /`; run buffers copy/paste (`y` / `p`, `ctrl-shift-c/v`, right-click)
  and take their colors from `cnf.terminal.*`.
- **Command buttons, terminal run buffers, hidden markup** (2026-12-03, `553de1b`):
  `⟦sh:LABEL|COMMAND⟧` buttons run commands in a VTE terminal inside the editor (terminal
  module), output kept as text and in a run history; `, /` hides hyperplaintext marks
  while the text stays editable. `doc/terminal_buttons_plan.md`.
- **File manager: jump labels at list end, key bar, image preview** (2026-12-01, `96d98ef`):
  easy jump no longer rebuilds the list (that reset the scroll, hiding the labels); a
  two-row nano-style key summary at the top; the preview pane shows images.
- **File manager: easy jump only for visible rows** (2026-12-01, `0ca0537`): `, o` then
  `s` labels just the rows scrolled into view (`Browser#easy_jump_visible_range`), so
  labels stay one key for a screenful.
- **Change log per file, step 6: encrypted files** (2026-11-29, `a000b9d`): an
  encrypted file's history is encrypted with its key and compared by its decrypted
  text; encrypting a file (or a new password) re-encrypts its history, keeping undo;
  recovery and undo after a restart work for encrypted files; no "Review diff" for
  them. The change log plan is finished (`doc/done/history_log.md`). Tests in
  `tests/test_buffer_history.rb`.
- **Change log per file, step 5: clear, opt out, renames, cleanup** (2026-11-29,
  `3cae710`): Edit ▸ Clear edit history of this file; a `.vimamsa/nohistory` file
  (or `undo.history.off_here`) turns history off for a folder; `history_file_renamed`
  / `history_file_deleted` move or delete a file's history ("Delete current file"
  uses it); `undo.history.cleanup` removes orphaned histories. Tests in
  `tests/test_buffer_history.rb`.
- **Change log per file, step 4: outside changes; no overwriting them on save**
  (2026-11-29, `2c9f004`): a file changed outside the editor (or put back to an older
  save) is one undo step when opened, and its history is kept; a reload while open is
  an outside change and a save point. Saving over a file something else wrote since it
  was opened or saved asks first (Overwrite / Reload / Review diff). Tests in
  `tests/test_buffer_history.rb`, `tests/test_save.rb`.
- **Change log per file, step 3: undo and redo after a restart** (2026-11-29,
  `d213472`): opening a file loads its history's undo and redo stacks
  (`history_load_undo`), so undo goes back past saves and restarts. With folds closed,
  undoing a loaded step opens them first and redoing back up closes them again.
  Tests in `tests/test_buffer_history.rb`.
- **Undoing a fold toggle keeps the fold** (2026-11-29, `e42d5c1`): undoing an open
  left the placeholder line as plain text, which a save then wrote into the file.
  Fold steps remember their fold (`@fold_steps`), and undo / redo add or remove the
  fold record with the text. Tests in `tests/test_fold.rb`.
- **Change log per file, step 2: crash recovery** (2026-11-29, `42dc4a8`):
  `lib/vimamsa/buffer_history.rb`. Every change, undo, redo and save is logged to the
  file's history; a file opened with unsaved changes in its history offers Load /
  Review diff / Discard. The `_vma_autosave` writer is removed (old autosave files are
  still offered). `.vimamsa/` goes into `.git/info/exclude`. Settings ▸ Behavior has
  the history settings. Tests in `tests/test_buffer_history.rb`.
- **Change log per file, step 1: `HistoryLog`** (2026-11-29, `c04922c`):
  `lib/vimamsa/history_log.rb`, one history file per file, next to it in
  `<folder>/.vimamsa/<name>.hist` (or the data dir): blocks with CRC, anchors, a base
  copy, `restore`, `text_at` (any point, over all saves), `file_state` (also an older
  save), a per-file size limit that keeps the newest steps, and encryption with the
  buffer's key. Not used by the editor yet. Tests in `tests/test_history_log.rb`.
- **Changesets, step 5: no more delta arrays** (2026-11-29, `268865a`): every call site
  builds a changeset (`add_change`, `delete_chars`, `insert_chars`); fold and unfold, reload
  from disk and `update_content` are one changeset each; LSP gets one change per edit.
  `add_delta`, `run_delta`, `INSERT` / `DELETE` and the dead btree code are removed.
- **Test fixes: Vim comparisons, keymap files in their own process, clipboard**
  (2026-11-29, `7b2d8f4`): the Vim comparison tests run real Vim with `+eval`
  (`tests/support/real_vim.rb`), not Neovim, and skip with the reason without one; the
  vim oracle runs `vim -N` (vi-compatible mode failed counts past the end). The vim
  keymap's `5dd` with fewer lines left now deletes to the end, as Vim does.
  `run_tests.rb` runs `test_vim_bindings` / `test_notepad_bindings` in their own process
  when named with other files. A paste whose clipboard read fails (empty, headless) puts
  the editor's own copy and no longer stops the test run.
- **Changesets, step 4: `compose`; one changeset per undo step** (2026-11-29, `ba3a663`):
  `ChangeSet#compose` / `compose_all`; an undo group is one composed
  changeset. `replace_range`, `replace_with_char` and whole-buffer search and replace are
  one change each; search and replace no longer replaces the buffer (`set_content`), so it
  can be undone and marks stay. Tests in `tests/test_changeset.rb` and
  `tests/test_buffer_changeset.rb`.
- **Changesets, step 3: positions mapped with `map_pos`** (2026-11-29, `3060ae7`):
  `ChangeSet#map_pos(p, assoc:)`; marks, bookmarks, edit positions, fold anchors and the
  cursor are mapped once per changeset (`Buffer#map_positions`), replacing `update_index`
  and `update_cursor_pos`. A mark inside deleted text now moves to where the text was,
  not before it. Tests in `tests/test_changeset.rb` and `tests/test_buffer_changeset.rb`.
- **Changesets, step 2: the buffer applies changesets** (2026-11-29, `a645f55`):
  `Buffer#apply_changeset` replaces `run_delta`, `add_change` / `buf.change { |c| … }`
  replace `add_delta` (both kept as adapters). The GTK view applies each changeset in one
  user action; undo groups hold changesets and undo applies `invert`. A changeset built for
  another buffer version, or that doesn't fit the text, is refused. Tests in
  `tests/test_buffer_changeset.rb`.
- **Changesets, step 1: the `ChangeSet` class** (2026-11-29, `f0c8dde`):
  `lib/vimamsa/changeset.rb` with `retain` / `delete` / `insert`, the `insert` / `delete`
  / `replace` constructors, `apply` / `apply!` on a String, `invert`, `each_edit` and
  `to_a` / `from_a`. A delete given as a length gets its text on apply; a delete whose
  text doesn't match the document is refused. Not used by the editor yet. Property tests
  with random documents in `tests/test_changeset.rb`.
- **Autosave can't skip an edit** (2026-11-29, `76fff73`): the timer thread only
  wakes up; the check and the write run on the main loop, through `write_file_safely`
  (a failed write keeps the previous snapshot). `@last_autosave` is the edit time of
  the text written, not when the write finished. Item 4 of `doc/code_review_report.md`
  (the full fix is `doc/done/history_log.md`). Tests in `tests/test_autosave.rb`.
- **Saving reports failure; no truncated files** (2026-11-29, `3f4fcb9`): the file is
  written on the main thread (`Buffer#write_contents_to_file`), into a temp file renamed
  over the target (in place for hard links, files of other users, unwritable dirs;
  symlinks followed; read-only files refused). `save` returns true / false / nil (dialog
  pending); on failure the buffer stays modified, the autosave is kept and `:file_saved`
  isn't called. `:wq` and Run Ruby only go on after a successful save; a failed Save As
  keeps the old name. Item 1 of `doc/code_review_report.md`; tests in `tests/test_save.rb`.
- **Encrypted buffers no longer autosave in plaintext** (2026-11-29, `2f4daf7`):
  `Buffer#autosave` returns early when `@crypt` is set; it wrote the decrypted text
  next to the encrypted file. Tests in `tests/test_autosave.rb`.
- **Tab completes file names on the command line** (2026-11-26, `ff4d443`): Tab
  completes the word before the cursor as a path (absolute, `~/`, or relative), anywhere
  on the line; after `a.` it still completes action ids. One match completes in place
  (`/` added for a directory), several to their common prefix, and the matches are listed
  in the message area at once (not on a second Tab). Hidden files only when the typed name
  starts with `.`. Spaces and shell characters are backslash-escaped, and `:e` unescapes
  them. Relative paths, in completion and in `:e` and `:!`, are relative to the current
  file's directory (the working directory for an unsaved buffer); `:!` now runs there.
- **Descriptive names for key bindings that lack one** (2026-11-26, `d83c9ef`): the
  last actions with an empty description got one (`bmark.select`, `bmark.delete`,
  `bmgr.select`, `bmgr.close`, `buf.diff`, `fexp.quit`); the dead `mode.minibuffer.end`
  (called an undefined `minibuffer_end`, never bound) was removed. A test fails for any
  action without a description.
- **Context menu: more items for a selection** (2026-11-26, `260ea05`): with a selection
  the right-click menu also has Delete selection, Join lines and Sort lines
  (`CONTEXT_MENU_ITEMS_SELECTION`). Left out on purpose: get numbers, LaTeX itemize, execute
  in terminal. Sort and reverse lines no longer drop the selection's trailing line end
  (the last line merged with the next). Tests: `tests/test_context_menu_selection.rb`.
- **Buffer view: scroll two rows past the end of the file** (2026-11-26, `ff89490`):
  `VSourceView#update_bottom_margin` sets `bottom_margin` to two rows of the editor font
  (`SCROLL_PAST_END_ROWS`, `font_row_height`), on view creation and on font change. The
  extra margin made a GTK bug show up more often (a short file in a fresh ScrolledWindow
  keeps a stale y offset and is drawn scrolled off); `watch_vadjustment` resyncs the view
  when its adjustment is reconfigured. Tests: `tests/test_scroll_past_end.rb`.
- **Outline panel (was "function panel"); works on generated pages and Markdown**
  (2026-11-25, `2721fc3`): renamed (`OutlinePanel`, `gui_outline_panel.rb`, actions
  `panel.outline.toggle` / `.refresh`, View ▸ "Toggle outline panel"). Old ids
  (`panel.funcs.*`, `toggle_func_panel`) are aliases, and saved layouts with `:func_panel`
  are read as `:outline_panel`. Headings are outlined before the file-name check, so the key
  bindings page, intro page and other generated buffers get an outline. Generated buffers use
  `Buffer#set_language` (sets `Buffer#lang` too), which refreshes the panel. Markdown `#`
  headings are outlined without LSP (not in code blocks). Not done: refresh while typing
  (the outline updates on buffer switch or language change only).
- **Piped input opens in a new buffer** (2026-11-24, `12b717c`): `ls | vimamsa` opens the
  text in a new unnamed buffer, in the running editor if there is one
  (`lib/vimamsa/stdin_input.rb`). Tests in `tests/test_stdin_input.rb`.

- **Optional AppImage with GTK 4.24 on Ubuntu 22.04** (2026-11-24, `6e1015b`..`b9c0999`):
  `scripts/appimage/build.sh --gtk-new`, needs glibc ≥ 2.35; the default build is
  unchanged. Also fixed on the way: a GTK 4.24 crash freeing closed views' gestures,
  restarting from an AppImage (now through AppRun). Plan: `doc/done/appimage.md`.
  Then switched to GTK 4.22.5 with glib 2.84 and pango 1.56 (a stack in use longer);
  full VM suite on the AppImage: 605 passed, 0 failed.

- **Leaving insert mode clears a shift-arrow selection** (2026-11-24, `2e162fd`).

- **Consistent, hierarchical action names** (2026-11-20, `7115ff8`..`2882944`): dotted ids
  (`move.word.next`, `buf.close`), the `a.` proxy, `ACTION_ALIASES` for the old ids, namespaces
  in Search for Actions and command-line completion. Left: drop the aliases after two releases.
  Plan: `doc/done/action_names.md`.

- **Parallel test runs: Docker containers plus the VM** (2026-11-24, `ed293fc`, `c69c011`):
  `run_tests_parallel.rb` runs `needs_desktop` files in the VM, the rest in Docker containers
  (`run_tests_docker.rb`), about 55-75 s instead of 200-230 s. clangd/stree tests now run.

- **Startup 22% faster; faster slow tests** (2026-11-24, `325ec97`, `e8a5b4d`): red-colors loaded on first
  use and no GC while starting (startup_speed_plan.md items 1-2; 3.53 s -> 2.74 s in the VM);
  window layout tests wait for the window instead of fixed sleeps; real-vim comparisons in parallel.

- **LSP attaches every file of a project; ruby-lsp tests really run** (2026-11-24, `88af52f`, `c53dfc4`):
  only the first file opened in a project got LSP (bug from the background start). The jump
  test asked for a definition ruby-lsp can't resolve and had been skipping since March.

- **Faster VM test runs** (2026-11-24, `d50e6ae`, `f469e1a`): one run at a time per VM (lock), a
  23 MB copy instead of 191 MB, the gem build reused while the extension is unchanged, the guest
  password off the command line; per-test times and a slowest-tests summary.

- **Function panel click keeps the editor focus** (2026-11-24, `4f65838`): clicking a function or
  heading moved the cursor but left the focus in the panel, so the cursor wasn't drawn.

- **LSP servers per project, started in the background** (2026-11-24, `23c0c14`): a server that
  can't start in one project (`bundle exec ruby-lsp` without a Gemfile) no longer disables the
  language everywhere; opening files (session restore) doesn't wait for a server to start.

- **Mode badge follows mode changes without a key** (2026-11-24, `5553d40`): a popup closed with
  the mouse left "F" on the badge until the next key.

- **Audio playback as a module, disabled by default** (2026-11-24, `86ef9be`): `audio.rb`,
  the ⟦audio:…⟧ media controls, `hpt_scan_audio`, the `audio.*` / `mode.audio` actions and the
  audio mode moved into `modules/audio/`; the old `cnf.audio.enabled` still enables it.
  Tests in `tests/test_audio.rb`.

- **Dictation review comments say their range; `, , k`** (2026-11-24, `48903f4`):
  `# COMMENT (next 3 lines): …` (`cnf.dictation.review_range`); `C , , k` enters dictation
  mode without listening.

- **Dictation code review mode** (2026-11-24, `aa8ab67`): `C , ; r` / `dictation c`;
  while a selection is up the mic records, and when it ends the transcript goes above the
  selection as `# COMMENT: …` (indent kept, wrapped, one undo step; edited selections are
  discarded). Session split into inline/review sinks. Plan: `doc/done/dictation_code_review.md`;
  tests in `tests/test_dictation.rb`.

- **`vimamsa --wait FILE` for git's core.editor** (2026-11-24, `936e8fe`): opens FILE in
  the running editor (or starts one in the background) and returns when its buffer is
  closed or the editor quits (`lib/vimamsa/wait_files.rb`). Tests in `tests/test_wait_files.rb`.

- **`J` joins lines as in Vim** (2026-11-23, `c3cb510`): next line's indent removed, no
  space for an empty/blank next line, a current line ending in whitespace, or a next line
  starting with `)`; cursor at the join point. Cases from Vim 9 in
  `tests/test_join_lines_vim.rb`.

- **`V , J <char>`: join the selected lines with a separator** (2026-11-23, `0d775ca`):
  action `sel.join.char`; lines stripped, empty ones dropped. `, J "` / `, J '` make a
  quoted comma list. Tests in `tests/test_text_transforms.rb`.

- **`V , S <char>`: split the selection into lines at a separator** (2026-11-25, `3f9bd70`):
  action `sel.split.char`, the inverse of `, J`; pieces stripped, empty ones dropped.
  `, S "` / `, S '` take the strings out of a quoted list, unescaped. Tests in
  `tests/test_text_transforms.rb`.

- **`<char>` bindings accept space** (2026-11-29, `e112cf2`): the key arrives as `"space"`, so
  `X <char>` never matched it; now it gets `" "`. Explicit `X space` bindings still win.
  `, J space` joins with spaces, `, S space` splits at runs of whitespace.

- **A binding without a key no longer exits the editor** (2026-11-23, `49cef79`):
  `bindkey "fexp ", ...` in custom.rb reached `fatal_error` (`exit!`) and quit at start
  silently. Now reported and skipped; `fatal_error` prints its message.

- **Startup warnings** (2026-11-23, `92b385a`): duplicate `"I <char>"` binding removed;
  no GtkSourceView language guess for the minibuffer's empty file name.

- **Demo playback: no user input while running; restart after edits** (2026-11-22,
  `5254114`): while a demo plays, the user's keys and clicks/drags in the text are
  ignored (`DemoPlayer.blocks_input?`, checked in `gui.rb` and `gui_sourceview.rb`), with a
  message to pause it. Paused, the editor can be used; if the text, cursor, mode or
  current buffer changed, continuing starts the demo from the beginning. Tests in
  `tests/test_demo_player.rb`.

- **XDG dirs instead of `~/.vimamsa`** (2026-11-22, uncommitted): generated files
  (session, buffer list, command and file history, file index, recorded macros,
  backups, crash reports, listen dir) go in `~/.local/share/vimamsa`; config stays in
  `~/.config/vimamsa` (`$XDG_DATA_HOME` / `$XDG_CONFIG_HOME` honored). `--user-dir`
  keeps both in one dir. The old files move once at start (`user_dirs.rb`). Tests in
  `tests/test_user_dirs.rb`, one of which fails on any fixed `~/.vimamsa` path.

- **Introduction page for first-time users** (2026-11-21, `6448bb9`): shown on
  the first start, from Help ▸ Introduction, with `:intro` or with `--intro`. It has
  inline buttons that start the demos, key names taken from the bindings, and a
  one-screen "Vimamsa for Vim users" page, plus a demo dropdown above the key log.
  `doc/done/intro_page.md`.

- **Switching files demo** (2026-11-21, `9399229`): Help ▸ Demos ▸ Switching files
  (`scripts/demo/demo_files_steps.txt`, on shapes.rb, report.rb and notes.txt): tab,
  browse mode h / l, and the file explorer (`, f`, then k / j and l). Demos can have
  several files, and a demo folder of their own.
- **Easy jump label feedback** (2026-11-21, `2125c34`): after the first key, matching
  labels show it bright yellow and bold, and the others are dimmed. The chosen label
  stays 0.15 s after the others go. `cnf.easy_jump.glow` (off: without a GPU it made
  easy jump about 60% slower). Tests in `tests/test_easy_jump.rb`.
- **Key hint below the row** (2026-11-21, `fef2d63`): `cnf.key_hint.y_offset` px
  below the cursor's row (above it if no room), right of the text it covers.

- **Demo player: loop, pause, speed, demos menu** (2026-11-21, `19e528c`): Help ▸
  Demos ▸ Basic editing / Easy jump (`scripts/demo/demo_easyjump_steps.txt`: moves
  `to_s` with v + easy jump, x, P). A demo loops, with the file restored, until
  stopped. Buttons above the key log (Pause/Continue, −, +), ✕ closes the key log
  (stopping the demo); actions `help.demo.pause` / `.faster` / `.slower` / `.stop` /
  `.easyjump`. Tests in `tests/test_demo_player.rb`.
- **Key hint next to the cursor** (2026-11-21, `19e528c`): while the key log is
  shown, a see-through bubble with a dashed border, right of the end of the cursor's
  line, shows the current mode (badge colors), the last key and action, then fades
  (`gui_key_hint.rb`). The key log is cleared at the start of each demo round. Easy
  jump labels are logged too (`log_jump_label`). Tests in `tests/test_keylog_panel.rb`.

- **`run_tests_vm.sh` ported to Ruby** (2026-11-21, `ac4251a`): `run_tests_vm.rb`, same env
  vars, arguments, steps and exit codes, standard library only; shared helpers in
  `scripts/lib/script_helpers.rb`. `run_e2e_vm.sh` and the docs point to it.

- **Resized window after maximize restored** (2026-11-21, `36c04d3`): GNOME's auto-maximize
  maximized a restored window that covers most of the screen, which was then saved
  as maximized. `VMAgui#undo_auto_maximize` unmaximizes it to the saved size.
  Test: `test_resized_after_maximize_restored` in `tests/test_window_layout.rb`.

- **Line ends in a treap** (2026-11-21, `96234a8`): `@line_ends` is a
  `LineTree` (`lib/vimamsa/line_tree.rb`), an implicit treap with one node per line
  (length, random priority, subtree line and character counts). It answers the Array
  methods the code used (`size`, `[i]`, `bsearch_index`, `bsearch`), so no call site
  changed. An edit costs about 0.005 ms at 100k lines, down from 6.3 ms, and lookups
  about 0.004 ms. Plan: `doc/done/line_tree.md`. Tests: `tests/test_line_tree.rb`.

- **Fast line ends for non-ASCII text** (2026-11-21, `57d3030`): `scan_indexes`
  (`string_util.rb`) counts characters only between consecutive matches, using byte
  offsets, instead of calling `MatchData#begin`, which counts from the start of the
  file each time. Loading the line ends of a 5.5 MB file with one non-ASCII character
  went from 13 s to about 0.1 s. `get_line_end` uses `bsearch` instead of `select`.
  Tests: `tests/test_line_ends.rb`.

- **Restore window geometry and view layout on startup** (2026-11-18, `99cd484`): window
  size/maximized, file/func/keylog panels with widths, two-column split and file, and
  minibuffer history height are saved per screen resolution (last 5) in the data dir
  and fitted to the current monitor on start. `idle_set_size` replaced by one
  `set_default_size` before show. Off in test mode or with `cnf.restore_layout = false`.
  Not yet checked in the VM: switching the guest resolution between runs.
- **Markdown (`.md`) syntax highlighting shows almost nothing with the bundled schemes**
  (2026-11-19, `7a92079`): `markup_overlay_styles` (`gui_settings.rb`) adds `def:heading`,
  `def:inline-code`, `def:link-text`, … to the generated overlay where the base scheme
  lacks them, colored from its keyword/string/comment/hyperlink styles. Optional step 2
  (hand-picked colors in `molokai_edit.xml`) not done.
