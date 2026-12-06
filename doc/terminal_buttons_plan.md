# Plan: command buttons, terminal run buffers, and hidden markup

Status: implemented 2026-12-03 (not committed yet), see "Implementation status"
at the end. Comments of two rounds worked in (see "Decisions").

## Goal

Hyperplaintext notes that work like a small control panel: text with
`⦁bold⦁` and headings shown without their marks, and buttons that run shell
commands. A running command is shown in a terminal emulator (VTE) inside the
editor. When it finishes, its output stays as plain text in a buffer, and every
run's output is kept.

Three parts:

1. **Run buffers** (terminal module). Run a command in a terminal inside the
   editor. When it exits, the buffer holds its output as text.
2. **Hidden-markup mode** (core). A per-buffer mode where hyperplaintext marks
   are hidden. The text stays editable, and `, t b` etc. work as before.
3. **Command buttons** (terminal module). `⟦sh:LABEL|COMMAND⟧` is drawn as a
   button. Clicking it, enter on it, or easy jump to it runs COMMAND in a run
   buffer.

Plus a small extra: **`shift!` in Insert mode** opens a picker for the markup
characters (`⟦ ⟧ ⦁ ╱ ❙ ◼`).

## Decisions

| # | Question | Decision |
|---|---|---|
| 1 | Hidden chars or the WYSIWYG plan's span model? | Hidden chars. No span model now; it may be reconsidered later for WYSIWYG. |
| 2 | Hidden markup on by default? | Off (`cnf.hpt.hide_markup = false`). The terminal module is off by default too. |
| 3 | Where a run buffer opens | In the other column if there are two, else in the current one. |
| 4 | Running a finished command again | A new run buffer; the old one is closed, its text stored in the run history. |
| 5 | Registers with marks, system clipboard without | OK. |
| 6 | Search on the visible text | Later. |
| 7 | Easy jump to buttons | In the first version. |
| 8 | Keys while a command runs | Non-interactive by default; `ctrl!` switches to interactive (keys to the program) and back. |
| 9 | Button markup | `⟦sh:LABEL|COMMAND⟧`, optional cwd `⟦sh:LABEL|COMMAND|/cwd⟧`. |
| 10 | Output only, no terminal | `⟦sh!:LABEL|COMMAND⟧`. |
| 11 | Launching file closed | Run buffers stay open. The file's row stays in the file view, gray. |
| – | Without the terminal module | Buttons don't run. They're drawn so it's clear the module is needed. No Open3 fallback. |
| – | External `gnome-terminal` (`term.line`) | Dropped. |
| – | Demo file | None. |
| A | Run history pruning | None: kept indefinitely, one file per run, so the user can delete runs by hand. |
| B | Gray row of a closed launching file | Shown while any of its run buffers is open (running or finished). |
| C | `debug.command` | Dropped. |
| D | cwd field | `|cwd=/tmp` always means the cwd; the bare form `|/tmp` works too (the path rule). |
| E | Kill key in `run` mode | `K` (capital). |

## Today (checked 2026-12-03)

- `modules/terminal/terminal.rb`: `VmaTerminal`, a `Vte::Terminal` embedded in a
  buffer at a child anchor, running a shell. "Copy to buffer" copies its visible
  rows. A module (Settings ▸ Modules), with `require "vte4"` done in `terminal_init`.
- `lib/vimamsa/terminal.rb`: `exec_in_terminal` starts an external
  `gnome-terminal` (used by `term.line` / `term.line.autoclose` via
  `Buffer#execute_current_line_in_terminal`). `command_to_buf` (`debug.command`)
  runs a command with `Open3.capture3` and puts its output in a new buffer.
- `lib/vimamsa/intro_page.rb`: on read-only help pages, `⦁` is hidden with an
  invisible GTK tag (`hpt_hidden`), and `hpt_skip_hidden_marks` moves the
  cursor off hidden chars. `⟦run:ACTION|LABEL⟧` links become `Gtk::Button`s at a
  child anchor. The anchor takes the place of a slot char that `help_page_text`
  adds, so the GTK buffer and the Buffer keep the same length. `hpt_skip_button`
  makes the cursor treat a button as one char. Only `help.*` and `app.demo`
  actions may run (`hpt_run_allowed?`).
- Images (`Buffer#add_image`) also use a child anchor in place of a char in the GTK
  buffer (the space of `"\n \n"`). That's the precedent for a widget standing in for
  a char of the file.
- `apply_style_markers` (`buffer.rb`) wraps a selection in `⦁…⦁`, `╱…╱`, `❙…❙`
  or `⟦…⟧`. `lang/hyperplaintext.lang` styles the marked text.
- The graphical file manager (`, o`) shows a two-row key summary at its top
  (`KEY_SUMMARY`), and its keys are a key binding tree mode (`gfile`).
- `doc/wysiwyg_plan.md` plans a different way to hide markup. There, the marks
  are taken out of the buffer when a file is opened: for `Run ⦁make⦁ now` the
  Buffer string is `Run make now`, and the bold is stored separately as a range
  (`4...8 bold`, the "span model"). Saving puts the marks back. This plan instead
  keeps `Run ⦁make⦁ now` in the buffer and only hides the two `⦁` on screen.

## 1. Run buffers (terminal module)

All of part 1 and part 3 live in the terminal module (`modules/terminal/`),
which is off by default. Part 2 is core, because it's useful without commands.

### Running

`term_run(command, cwd:, interactive_view: true, launched_from: nil)`:

- Creates a buffer named `$ COMMAND` (no file name, so it's never saved by
  accident). It opens in the **other column** if there are two columns, else in
  the current one.
- Starts `bash -c COMMAND` in `cwd` through `Vte::Terminal#spawn_async`, with the
  user's environment (the host environment the AppImage restores,
  `restore_host_env`). The default `cwd` is the directory of the launching file,
  else the editor's current directory. Buttons can give their own (part 3).
- While the command runs, the column's text view is replaced by the **run
  view**: the VTE widget, with a two-row key summary above it, as the file
  manager has. It uses the editor-area tool host (`editor_tool_api_plan.md`),
  scoped to that buffer: switching to another buffer shows its text view, and
  switching back shows the run view again. The process keeps running in the
  background.

### Keys: non-interactive by default, `ctrl!` for interactive

The run view starts **non-interactive**: keys go to the editor, in a key binding
tree mode `run` (editor-wide, like `gfile`). The program gets no keys.

| key (mode `run`) | action |
|---|---|
| `ctrl!` | interactive: every key goes to the program |
| `j` / `k`, `ctrl-d` / `ctrl-u`, `g g` / `G` | scroll the terminal |
| `b` / `tab` | back to the previous buffer (`buf.switch.last`); it keeps running |
| `K` | kill: SIGTERM, then SIGKILL after 2 s |
| `y` / `p` | copy the terminal's selection (to the clipboard and the registers) / paste the clipboard into the program |
| `Y` | snapshot: copy the terminal's text so far into a new plain buffer |
| `?` | help |

In **interactive** mode every key goes to the program, including esc, ctrl-c and
`:`, so vim, less, htop and REPLs work. Only `ctrl!` (ctrl pressed and released
alone, which programs never see) is the editor's: it returns to non-interactive.
`ctrl-shift-c` / `ctrl-shift-v` copy / paste, as in terminal programs (and in
rterm, `~/Drive/code/terminal`), and right-click opens a Copy / Paste menu. The
colors are rterm's scheme (`cnf.terminal.foreground` / `background` / `palette`).
This uses the existing passthrough (`@kbd_passthrough`), plus one check for
`ctrl!` in the key handler (`gui.rb`).

The key summary above the terminal shows the mode and its keys:

```
RUN  ctrl! interactive   j/k scroll   b back   K kill   y snapshot   ? help
     $ make test   running 12 s   cwd ~/proj
```

In interactive mode the first row is `INTERACTIVE  ctrl! back to run mode`.

### When the command exits

- The buffer's text becomes the terminal's whole contents: scrollback plus
  screen, from `get_text_range_format(:text, …)`, with trailing blanks trimmed.
  A last line says how it ended: `[exit 0 · 3.2 s · 2026-12-03 10:12]` (or
  `[killed]`).
- The run view is removed and the normal text view comes back. The buffer is
  plain text from now on: search, yank, save as.
- The output is also written to the **run history** (below).
- Colors and other formatting are lost (VTE gives the text only), which is fine
  for now. Later: keep them by converting the VTE attributes to hyperplaintext
  markup (bold → `⦁…⦁`, colors → a color mark), which the hidden-markup mode
  then shows (see "Later").
- Full-screen programs (vim, htop) leave only their last screen.
- Scrollback is limited by `cnf.terminal.scrollback` (default 10 000 lines).
- If the run buffer isn't current when the command exits: a message
  `make test finished (exit 0)`.

### Output only: `⟦sh!:…⟧`

A button written `⟦sh!:LABEL|COMMAND⟧` runs without a terminal. The run
buffer shows the output as text, appended as it arrives (a reader thread, with
the text added through `GLib::Idle.add`), and the same exit line at the end. The
command gets no input (stdin is `/dev/null`). Useful for `git status`, `ls`,
`make` and the like, where there's nothing to type and plain text is easier to
read from the start.

### Running again, and the run history

Pressing the same button (same launching file and command) again:
- **still running:** switches to its run buffer;
- **finished:** the old run buffer is closed and a new one is started. Nothing is
  lost: every finished run is in the run history.

**Run history:** each finished run is written to its own file,
`~/.local/share/vimamsa/runs/YYYY-MM/<time>-<command slug>.txt`, with a header:
the command, cwd, launching file, start time, duration and exit status. Then
the output. There's no index file: a run is just its file, so deleting files by
hand (or a whole month directory) is all the cleanup there is, and nothing goes
stale. Listing reads the headers. Runs are kept indefinitely; the editor never
deletes them. For now there's only an action `term.runs` that opens the runs
directory in the file manager. A real interface (the runs of this file / this
button, diff between two runs) comes later.

Closing a running buffer asks whether to kill the command.

### In the file view (left panel)

Run buffers are shown **under the file that launched them**, one level below
its row, in the order they were started:

```
📂 ~/notes
    ● tasks.txt
        ▶ $ make test            (running)
        ✓ $ git status           (exit 0)
        ✗ $ ./deploy.sh          (exit 1)
    ideas.txt
    old.txt                      (gray: closed, but has run buffers)
        ✓ $ make
📂 *
    $ htop                       (term.run, no launching file)
```

- The run buffer remembers its launching file: `Buffer#launched_from` (the
  file's path; also kept when the launching buffer is renamed or saved as).
  `grouped_buffers` (`gui_file_panel.rb`) leaves run buffers out of the
  directory groups and puts them as `children` of their file's entry. `refresh`
  appends them as child rows of the file row. The tree view is already a
  `Gtk::TreeStore`, so it's one more level.
- The icon shows the state: `▶` running, `✓` exit 0, `✗` other exit or killed.
  The row updates when the command exits.
- Clicking a row, `select_adjacent` (next/previous buffer in panel order) and
  the panel's easy jump all include the child rows, in display order.
- **When the launching file is closed,** its run buffers stay open, and the
  file's row stays in its directory group, **gray**, with them under it.
  Clicking the gray row reopens the file. The gray row stays while any of its
  run buffers is open, running or finished, and goes away when the last one is
  closed.
- Run buffers started with `term.run` / `term.run.line` from a buffer that has a
  file go under that file too. Without a file they go to the `*` group, like
  other unnamed buffers.

### Actions

- `term.run`: asks for a command, runs it in a run buffer.
- `term.run.line`: runs the current line, or the selection, in a run buffer.
  Replaces `term.line`.
- `term.runs`: opens the run history (above).
- **Dropped:** `exec_in_terminal` (the external `gnome-terminal`), `term.line`,
  `term.line.autoclose`, `Buffer#execute_current_line_in_terminal`, and
  `debug.command` (`command_to_buf`, `command_to_buf_callback`), with their
  entries in `actions.rb`. `lib/vimamsa/terminal.rb` is then empty and removed
  (from `rbvma.rb` too).

## 2. Hidden-markup mode (core)

### What it is

A per-buffer toggle, `style.markup.toggle` (menu View ▸ Hide markup, key
`C , /`). Off by default (`cnf.hpt.hide_markup = false`). When it's on:

- The marks are hidden: `⦁` `╱` around bold/italic, `❙` around titles, the
  leading `◼…` and the space after it in headings, and the brackets of plain
  `⟦file⟧` links. The styles stay, since `hyperplaintext.lang` still sees the
  raw text.
- `⟦sh:…⟧`, `⟦sh!:…⟧` and `⟦run:…⟧` links are buttons (part 3), and `⟦img:…⟧`
  images as now.
- The text is **editable**. Only buttons (and images) can't be edited from the
  inside.

It's always on for read-only help pages, as now. A status bar badge `HPT` shows
when it's on. The mode is remembered per file (`hpt_hidden.json` in the data dir).

Later: an option to show the markup of **the cursor's line only**, instead of
switching the whole buffer with `C , /` (see "Later").

### Same text, hidden chars

The Buffer string, the GTK buffer and the file keep the marks exactly as they
are. Hiding is only the invisible GTK tag that help pages already use. So:
saving, undo, the change log, folds, search & replace, LSP and syntax
highlighting are unchanged, and toggling the mode never touches the text.

The cost is that the cursor and the editing commands have to step around chars
that can't be seen. That is the rest of this section.

### Keeping the tags up to date

After each change (`Buffer#apply_changeset` → `GtkView#handle_deltas`), the
lines it touched are re-scanned, and the tag is removed and applied again on
them only. A mark can only pair with one on the same line (`⦁[^⦁\n]*⦁`, as in
the .lang), so a change never needs more than its own lines. An unpaired `⦁`
(while typing the second one) stays visible, so you can see what's going on.

### Cursor: hidden chars take no space

- The cursor never rests on a hidden char. After every motion it moves off one,
  in the direction it was moving (`hpt_skip_hidden_marks`, made to work in
  editable buffers too).
- **Columns count visible chars only.** For `j`/`k`, `0`/`$` and `|`, the cursor
  column (`cpos`) is computed without hidden chars, so moving down through
  `⦁bold⦁` lines doesn't drift. This is the one change in `buffer_cursor.rb`
  (a `visible_col(pos)` / `pos_at_visible_col(line, col)` pair, used only when
  the mode is on).
- Word motions (`w`, `b`, `e`) treat marks as nothing (part of the word they
  touch).

### Typing at a style's edge

Insert goes before the char at the cursor. With `a⦁bold⦁ c`:

- cursor on `b` → insert goes inside the bold;
- cursor on the space after `bold` (the closing `⦁` is skipped) → insert goes
  after the closing mark, so it isn't bold.

So text typed after a bold word isn't bold, and text typed before its first
letter is. That's like most editors' default. To make a bold word longer, type
inside it, or select and `, t b` again.

### Deleting

- `x`, backspace and `dw` on visible text delete only visible chars. The
  hidden marks around them stay.
- A range delete (`d` motion, visual `d`, `c`) that contains **both** marks of a
  pair deletes them with the text. If it contains **one** mark of a pair, that mark
  is kept (left out of the range), so the remaining text keeps its style.
- When a pair is left with nothing between them (`⦁⦁`), the pair is deleted.

Implemented as one function that adjusts a delete range in hidden mode,
`hpt_adjust_delete_range(range)`, called where range deletes are made (vim
operators, visual delete). That keeps the rules in one place.

### Yank and paste

- Registers keep the raw text with marks, so `y`/`p` inside the editor keeps the
  formatting.
- The system clipboard gets the text without marks (`apply_style_markers(:clear)`),
  for pasting into other programs.

### `, t b` and friends

`style.bold` etc. keep working as they do: they wrap the selection in marks
(`apply_style_markers`). The change re-tags the line, so the marks disappear at
once and the text shows as bold. The visual selection is in raw positions, so a
selection that starts or ends next to a hidden mark wraps the visible text as
expected. `, t c` (clear) removes the marks in the selection, as now.

### Search

Searches run on the raw text, so `foo bar` doesn't match `foo ⦁bar⦁`. Search
on the visible text comes later.

### Typing the markup characters: `shift!` in Insert mode

`shift!` (shift pressed and released alone) in Insert mode opens a small overlay
at the cursor with the markup characters, each with a key:

```
a ⟦   s ⟧   d ⦁   f ╱   g ❙   h ◼   j ⟦sh:|⟧   esc cancel
```

Pressing a key inserts that text and closes the overlay. The labels are letters,
home row first as in easy jump (first digits). The list is
`cnf.hpt.insert_chars` (an array of strings, so a whole snippet like `⟦sh:|⟧`
works too; after a snippet, the cursor goes to its first `|`, so the label can be
typed there). It works in any
buffer, with or without hidden markup. Implemented as a key binding tree mode
with one binding per entry, built from the setting, so it's in the key log and
can be recorded in a demo.

## 3. Command buttons (terminal module)

### Markup

```
⟦sh:Run tests|make test⟧
⟦sh:Recent commits|git log --oneline | head -20⟧
⟦sh:Build in tmp|make all|/tmp⟧
⟦sh!:Status|git status⟧
```

- `sh:` then LABEL, then `|COMMAND`, then optionally `|CWD`. The label ends at
  the first `|`. COMMAND may contain pipes. The last `|`-field is the cwd when:
  - it starts with `cwd=` (`⟦sh:Build|make all|cwd=/tmp⟧`): always, whatever
    follows; or
  - without `cwd=`, it looks like a directory: it starts with `/`, `~` or `.`, and
    has no spaces (`⟦sh:Build|make all|/tmp⟧`).

  Otherwise it's part of the command. `cwd=` is optional; it's there for the
  cases the short form can't tell apart. To pipe into something that starts with
  `/` (`… | /usr/bin/sort`), give a cwd, or an empty one (`|cwd=`, or a trailing
  `|`): `⟦sh:Sorted|ls | /usr/bin/sort|cwd=⟧`. An empty cwd means the default.
- CWD may be relative: to the file's directory.
- `sh!:` instead of `sh:` runs output-only (part 1, "Output only").
- Without a COMMAND (`⟦sh:make⟧`), the label is the command too.
- `⟦run:ACTION|LABEL⟧` (editor actions, as in intro.txt) are drawn the same
  way, with the same allow-list as now. (Its fields stay ACTION first, so
  existing pages keep working.)

### Drawing

In hidden-markup mode each link is one `Gtk::Button` at a child anchor. The
anchor takes the place of the link's `⟦` in the GTK buffer (as an image takes
the place of a space), and the rest of the link is hidden with the tag. So the
GTK buffer and the Buffer keep the same length and offsets, and the file keeps
the link text. (Help pages add a slot char instead; a file can't have one, and
this way they can share one code path.)

When a change touches a link's line, its button is recreated (part 2's
re-scan). Outside the mode, the link is text in link color, and enter on it
runs it (as `⟦run:⟧` links do now).

**Without the terminal module** (or VTE missing), `⟦sh:…⟧` buttons are still
drawn, so the page looks the same, but **dimmed, with a dashed border**.
Activating one shows: "Command buttons need the Terminal module (Settings ▸
Modules)". The drawing (part 2) is core and only asks whether a handler is
registered for `sh:` links. The module registers it, so core doesn't depend on
VTE.

**Risk:** some code may read text from the GTK buffer (where the `⟦` is now
U+FFFC) instead of the Buffer. The prototype checks this first (`grep
vbuf.text`, `get_text`, iterators' `char`). Images have run this way for a
long time, which is a good sign.

### Buttons are one char

- The cursor stops on the button as on one char (`hpt_skip_button`, for
  editable buffers too). `l`/`h`/`w` step over it.
- **The full command shows when the cursor is on a button:** a small overlay
  just below it, like a tooltip, with the command and its cwd:
  `$ git log --oneline | head -20   (in ~/proj)`. It's drawn the way the easy
  jump labels and key hints are, so it doesn't change the text. The mouse
  pointer over a button shows the same text as a tooltip.
- **Enter** (Command mode) on a button activates it. **Easy jump** (`s`) labels
  buttons as well as words, so `s` + label jumps to a button, and enter runs it.
- Typing can't go inside a button: an insert at a position inside the hidden
  link goes before the button.
- `x` / backspace / a range delete that touches a button deletes the whole link.
  Undo brings it back.
- To edit a button's label, command or cwd: turn the mode off (`C , /`), edit,
  turn it on. Or action `style.button.edit` (key `C , t e` on the button) opens a
  form with Label, Command and Directory fields.

### Safety

Any `.txt` file can contain buttons, including downloaded ones, so a click must
not run a stranger's command:

- The first time a button's command is run, a dialog shows the command and
  the directory: **Run once / Always for this command / Cancel**.
- "Always" saves a trust entry in `~/.local/share/vimamsa/trusted_commands.json`:
  under the file's real path, a SHA-256 of that one command (kind, command and
  cwd). The file's other commands, and a changed one, still ask: trusting the
  whole file would also trust commands the dialog never showed (first built
  that way; changed for 0.1.30).
- `cnf.hpt.trusted_dirs` (default `[]`): files under these directories never ask
  (e.g. `~/notes`).
- Buttons in files that aren't trusted look the same; the check is on click.

## Later (not in this plan)

- **Run history interface:** list the runs of the current file or button, open
  one, diff two runs (the data is stored from the start).
- **Colors in run output:** convert VTE's attributes to hyperplaintext markup
  when a command finishes, so bold and colors survive as text the hidden-markup
  mode can show.
- **Markup of the cursor line only:** show the raw markup of the line the
  cursor is on, and hidden markup everywhere else, as an alternative to toggling
  the whole buffer.
- **A syntax layer for the marks:** the hidden-markup features (hide, re-tag,
  cursor and delete rules, `, t b`) ask a syntax object what bold, italic,
  headings and links look like in the raw text, instead of hard-coding `⦁` etc.
  Hyperplaintext is the first one. A module or the user can define others
  (Markdown `**bold**`, HTML `<b>`), so the same editing works for `.txt`, `.md`
  and `.html` files. Build part 2 so that the mark patterns are in one place
  (`HPT_MARKS`: name, open/close regexps, style), so this is a refactoring,
  not a rewrite.
- **Search on the visible text** in hidden-markup mode.
- **The span model** (`doc/wysiwyg_plan.md`), if hidden chars turn out to be
  too limiting for WYSIWYG editing.

## Phases

1. **Run buffers** (terminal module): `term_run`, the run view with its key
   summary, `run` mode and `ctrl!` interactive mode, text when done, the run
   history, `term.run` / `term.run.line` / `term.runs`, run buffers under their
   launching file in the file view (gray row for a closed file). Drop
   `exec_in_terminal`, `term.line*` and `debug.command`. Useful on its own.
2. **Hidden-markup mode, cursor and tags** (core): the toggle, `HPT_MARKS`, tag
   re-scan on change, cursor skip in editable buffers, visible columns. `, t b`
   works here.
3. **Editing rules:** typing at edges, `hpt_adjust_delete_range`, yank without
   marks to the clipboard, the `shift!` character picker.
4. **Command buttons:** anchor in place of `⟦`, buttons as one char, the command
   overlay, enter, click and easy jump, `⟦sh!:…⟧`, cwd, the trust dialog,
   `style.button.edit`, the dimmed look without the module, help pages on the same
   code path.
5. **Polish:** settings in Settings ▸ Modules ▸ Terminal, docs (README and the
   key bindings page). No demo file.

Each phase ends with its tests passing in the container and VM runs.

## Tests

- **Run buffers** (`tests/test_run_buffer.rb`, needs the terminal module; skips
  without VTE):
  - `echo hi; exit 3` leaves `hi` and `[exit 3 …]` in the buffer, and a file in
    the run history with the same text and the header.
  - Non-interactive by default: a typed `x` doesn't reach `read x`. After `ctrl!`,
    `abc enter` does, and the buffer ends with `got abc`. `ctrl!` again returns
    to `run` mode.
  - `b` leaves it running and switching back shows the run view. `K` kills
    `sleep 100`.
  - Running a finished button again closes the old buffer, opens a new one, and
    both runs are in the history.
  - With two columns the run buffer opens in the other one.
  - `⟦sh!:…⟧` output arrives as text while the command runs, with no VTE.
  - File view: a run buffer's row is a child of its launching file's row, with
    `▶` while running and `✓`/`✗` after. `select_adjacent` visits it right after
    its file. Closing the file leaves a gray row with the run buffers under it.
    Closing the last of them removes the gray row.
- **Hidden markup** (`tests/test_hpt_hidden_markup.rb`): the tag is on exactly
  the marks of `a ⦁b⦁ ╱c╱ ❙T❙ ◼ H`; `l`/`h` never stop on a mark; `j` keeps the
  visible column across `⦁bold⦁` lines; typing at both edges of a bold word; `x`,
  `dw`, a visual delete over one mark and over a pair; `⦁⦁` is removed; visual
  `, t b` gives `⦁x⦁` in the buffer and hides the marks; toggling the mode never
  changes the text; save writes the same bytes as without the mode; the `shift!`
  picker inserts each entry of `cnf.hpt.insert_chars`.
- **Buttons** (`tests/test_hpt_buttons.rb`):
  - Parsing: label, command with pipes, cwd (absolute, `~`, relative), `cwd=`
    and the short form, `cwd=` with a value the short form wouldn't take
    (`cwd=my dir`), the empty cwd field, `sh!`, no command.
  - A button per link with the right label. Buffer text and GTK buffer length
    agree.
  - Enter on a button and easy jump + enter call `term_run` (stubbed) with
    command and cwd. The command overlay shows the full command while the cursor
    is on the button.
  - `x` deletes the whole link and undo restores it.
  - The trust dialog appears once, and "Always" is remembered until a command
    changes.
  - With the module off: the button has the dimmed style, and activating it
    shows the message and runs nothing.
- **E2E** (desktop): click a button, `ctrl!`, type into the running program,
  wait for exit, check the text.

## Open questions

None at the moment. Add comments anywhere in the file.

## Implementation status (2026-12-03)

Done, with tests (`tests/test_run_buffer.rb`, `tests/test_hpt_hidden_markup.rb`):
- Part 1 in `modules/terminal/run_buffer.rb` (loaded by `terminal.rb`): `term_run`,
  `RunJob`, `RunView` (an overlay over the column's text view, so the column keeps
  its text view and code that reads it works), mode `run` (a minor mode of command),
  `ctrl!` interactive mode (`VMAgui#passthrough_watch`), output-only runs, the run
  history, `term.run` / `term.run.line` / `term.runs`, the close guard
  (`Buffer#close_guard`), run buffers under their file in the file panel
  (`Buffer#launched_from`, `#panel_icon`; gray rows with negative ids).
  `lib/vimamsa/terminal.rb` (`exec_in_terminal`, `term.line*`, `debug.command`) removed.
- Part 2 and 3 in `lib/vimamsa/hpt_markup.rb`: `Buffer#hpt_hidden`, re-tagging in
  `GtkView#handle_deltas`, cursor skip, visible columns for j/k, `hpt_adjust_delete`
  and empty-pair removal in `Buffer#add_change`, clipboard without marks (paste puts
  the register's text back), the `shift!` picker (mode `hptchars`), buttons (anchor
  in place of `⟦`, `VSourceView#replace_char_with_anchor`), the command overlay,
  enter / click / easy jump on buttons, `style.button.edit`, the `HPT` status
  indicator, dimmed buttons without a handler.
- Trust (`term_button_run`): dialog, `trusted_commands.json`, `cnf.hpt.trusted_dirs`.

Changed from the plan:
- Keys: `C , /` (toggle; first `C , t m`) and `C , t e` (edit button), not `C , h m` / `C , h e`:
  `C , h` is `file.history`, and a longer binding under it would make `, h` wait for
  another key. Action ids are in the `style` namespace (`style.markup.toggle`,
  `style.button.edit`, `style.char.pick*`).
- The run view is an overlay of the column, not the editor-tool host (that one is
  single and not tied to a buffer).
- `spawn_async` crashes ruby-gnome's VTE binding; `Vte::Terminal#spawn` (synchronous
  start) is used, which prints a harmless GLib warning.
- The hidden-markup mode is remembered per file across restarts, not only in the
  session: the last `C , /` of each file goes to `hpt_hidden.json` (data dir, at
  most 1000 files), and wins over `cnf.hpt.hide_markup`.

Not done:
- Help pages still use their own button code (slot char), not the hidden-markup path.
- Not checked by hand in the GUI yet (only the integration tests): the look of the
  run view, the buttons and the command overlay.
