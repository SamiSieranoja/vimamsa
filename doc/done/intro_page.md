# Introduction page for first-time users

Done 2026-11-21 (`6448bb9`). Code: `lib/vimamsa/intro_page.rb`, pages
`help/intro.txt` and `help/vim_intro.txt`. Tests: `tests/test_intro_page.rb`.

## What it does

A short page that opens on the first start and from Help ▸ Introduction. It has
buttons that start the demos and open the other help pages, and a one-screen page
for Vim users (Help ▸ Vimamsa for Vim users).

## How it works

### A hyperplaintext page in a read-only buffer

The pages are hyperplaintext templates (`help/*.txt`, shipped in the gem), opened in
buffers with the hyperplaintext language, like the key bindings page
(`show_help_page`). So they're ordinary editor buffers: moving, searching and the key
log work. Help buffers are read-only (`Buffer#read_only`; `add_change` refuses
edits), aren't saved in the session or file history, and opening a page again
switches to its buffer.

### `⟦run:<action>|<label>⟧` links and buttons

- Enter on the link (or the context menu) runs the action (`hpt_run_link`). Any
  `.txt` file can contain such a link, so only allowed actions run
  (`hpt_run_allowed?`: `help.*` and `app.demo`); others just show a message.
- On a help page, each link is shown as a `Gtk::Button` with the label after `|`
  (`help_add_run_buttons`). The link text stays in the buffer, hidden by an
  invisible tag, and the button sits at a child anchor in place of a space before
  the link (GTK doesn't draw a widget that follows invisible text). The cursor skips
  the hidden text onto the button, and enter there runs the link.
- In ordinary files a `⟦run:…⟧` link works with the keyboard and the context menu
  but gets no button: that would need a placeholder character in the file, as
  images have.
- `⟦help:…⟧` targets: `keybindings`, `vim_conflicts`, `intro`, `vim_intro`.

### Placeholders filled from the live bindings

- `{key:<action>}` becomes the action's first Command mode binding, as on the key
  bindings page (`help_key_text`); an unbound action shows its menu path or `:`
  command. So the page is right for every keymap and for rebinds.
- `{demos}`: the demo list, from `DemoPlayer::DEMOS` (`title:`, `desc:`,
  `action:`), with lengths from `DemoPlayer.duration`.
- `{vim_key_table}`: the "keys that do other things" table on the Vim page
  (`help_vim_key_table`), checked against the live bindings by a test.

### When it's shown

- On start when `cnf.intro.show_on_startup` is true (the default). It's set to false
  once the page has been shown, so normally only the first start shows it. The
  setting is in Settings ▸ Behavior, and the page's last button changes it.
- Not when files are given on the command line, a session is restored,
  `cnf.startup_file` is set, or in test mode (`intro_on_startup?`).
- `--intro` shows it whatever the setting says, without changing it.
- Always available: Help ▸ Introduction, the `help.intro` action, `:intro`.

### Demos

- A demo started from the page returns to the page when it's stopped or finishes.
- The demo controls above the key log have a dropdown of the demos (on its own row,
  so the panel keeps its width). Switching keeps the speed setting.
- The Help ▸ Demos menu, the intro page and the dropdown all read
  `DemoPlayer::DEMOS`, so a new demo is added in one place.
