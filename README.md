# Vimamsa

Vi/Vim -inspired experimental GUI-oriented text editor written with Ruby and GTK.

<!-- toc -->

- [Download (AppImage)](#download-appimage)
- [Install as a Ruby gem](#install-as-a-ruby-gem)
  * [Other install options](#other-install-options)
- [Run](#run)
- [Demo](#demo)
- [Key bindings](#key-bindings)
- [Current limitations](#current-limitations)

<!-- tocstop -->

## Download (AppImage)

[![Latest release](https://img.shields.io/github/v/release/SamiSieranoja/vimamsa?label=latest%20release)](https://github.com/SamiSieranoja/vimamsa/releases/latest)

The easiest way: one file, nothing to install (Ruby, GTK and everything else
the editor needs are inside it).

1. Download [Vimamsa-x86_64.AppImage](https://github.com/SamiSieranoja/vimamsa/releases/latest/download/Vimamsa-x86_64.AppImage),
   the latest release (each release also has the file with its version in
   the name, e.g. Vimamsa-0.1.28-x86_64.AppImage: [Releases](https://github.com/SamiSieranoja/vimamsa/releases)).
2. Make it executable and run it:
   ```bash
   chmod +x Vimamsa-x86_64.AppImage
   ./Vimamsa-x86_64.AppImage [file]
   ```
   (or in the file manager: Properties ▸ "Allow executing file as program", then
   double-click it).

On the first start it adds Vimamsa to the application menu. If you move the
file, start it once from the new place to update the menu entry. To update, download the new
version over the old file.

Requirements: x86_64 Linux with glibc 2.35 or newer: Ubuntu 22.04, Linux Mint 21,
Debian 12, Fedora 36, Arch, openSUSE Tumbleweed or newer. It bundles GTK 4.22. On an
older system it stops at start with `GLIBC_2.35 not found`; use the gem install
below instead.
If your home directory is mounted `noexec`, move the file to a place where programs
can run.

The AppImage is built by [GitHub Actions](.github/workflows/appimage.yml) from the
tagged source. To check that a downloaded file came from this repository's build
(needs the [GitHub CLI](https://cli.github.com/)):
```bash
gh attestation verify Vimamsa-x86_64.AppImage --repo SamiSieranoja/vimamsa
```

## Install as a Ruby gem

Requirements:
 - Ruby 3.2+
 - GTK 4

On Ubuntu (24.04):
```bash
sudo apt install ruby-dev build-essential pkg-config \
  libgtk-4-dev libgtksourceview-5-dev libvte-2.91-gtk4-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
sudo gem install vimamsa
```

On macOS (with [Homebrew](https://brew.sh/)):
```bash
brew install gtk4 ruby
gem install vimamsa
```

### Other install options

Install from sources:

```bash
git clone https://github.com/SamiSieranoja/vimamsa.git
cd vimamsa
gem build vimamsa.gemspec 
sudo gem install ./vimamsa-0.1.*.gem

```

## Run
```bash
vimamsa
```

Install packages for optional features:
```bash
sudo apt install ack-grep clang-format
```

To edit git commit messages in vimamsa, save and close the buffer when done
(`vimamsa --wait` returns when the file's buffer is closed):
```bash
git config --global core.editor "vimamsa --wait"
```

For customization, edit `~/.config/vimamsa/custom.rb` (Settings ▸ Customize).

Vimamsa keeps the files you edit (custom.rb, settings.rb, styles, bookmarks,
named macros) in `~/.config/vimamsa`, and the files it generates (session,
histories, file index, backups, crash reports) in `~/.local/share/vimamsa`
(`$XDG_CONFIG_HOME` / `$XDG_DATA_HOME` if set). `--user-dir DIR` puts both in
DIR. Files of older versions in `~/.vimamsa` or `~/.config/vimamsa` are moved to
their new places at the first start.

## Demo


https://github.com/user-attachments/assets/fd904082-c0ea-4426-b002-1e26072ea5f8



Moving with `h j k l` and `w e b`, `y y p`, `d d`, undo `u` / redo `ctrl-r`,
typing in Insert mode and back to Command mode with `ctrl` (press and release
it alone), selecting in Visual mode, and easy jump (`s`: type a word's label to
jump there). The key log panel on the right (View ▸ Toggle
key log panel) shows each key and the action it ran.

The editor plays this demo and others itself: the introduction page (shown on
the first start, and from Help ▸ Introduction) has a button for each. It also
links to a one-screen summary for Vim users (Help ▸ Vimamsa for Vim users).
`vimamsa --intro` shows the introduction page at start whatever the settings
say.

## Key bindings

The default keybinding scheme, "vimlike", is close to Vim. It keeps the Vim
bindings and changes a few keys for its own features. For the full list, see
the menu item "Help ▸ Show key bindings" and the file
lib/vimamsa/key_bindings_vimlike.rb. You can switch the scheme in Settings
("Keybinding scheme", applied after a restart) or with
`cnf.keybindings.scheme = "vim"` in ~/.config/vimamsa/settings.rb:

 - `vimlike` (default): Vim keys plus the extra bindings below
 - `vim`: plain Vim bindings
 - `notepad`: non-modal, stays in insert mode (gedit/notepad style)

Keys that work much like in Vim:

In Command mode:
```text
h j k l w b e W B E 0 ^ $ gg G <count>G f F t T ; * / n N : gf g;
i a A I o J p P D Y S u ctrl-r . x ~ r<char> R v m<char> '<char> `<char>
q<char> @<char> "<char> ctrl-f ctrl-b ctrl-d ctrl-u ctrl-a
```
Operators `d c y gU gu g~ > <` combine with the motions above and with text
objects (`iw aw i( a" it ...`), e.g. `d w`, `c i w`, `y y`, `> >`.

In Visual mode:
```text
d x y c J u U ~ gU gu > < iw aw ...
```

The keys that work differently from Vim are listed in the tables below
(the full list of conflicts is in doc/vimlike_vim_conflicts.md).

Syntax:

 - `ctrl!` means press and immediately release the ctrl key. Triggered by the key up event when no other keys were pressed between the key down and key up events.
 - `ctrl-x` means press and hold the ctrl key, press x.
 - `, a` means press `,`, then `a`.

**Command mode**

| Key | Action |
|---|---|
| `ctrl!` | Switch between command and insert modes |
| `shift!` `s` | Save file (press and release shift, then `s`) |
| `s` | Easy jump (similar to Vim [EasyMotion](https://github.com/easymotion/vim-easymotion)): type a word's label to jump there |
| `z` | Enter BROWSE mode |
| `O` | Move to end of line |
| `X` | Insert an empty line below |
| `tab` | Switch between current and previous buffer |
| `M` | Run the last recorded macro |
| `enter` | On a link: open url in browser. On `/path/to/file.txt:linenum`: open the file, jump to linenum |
| `space <char>` | Insert character `<char>` |
| `ctrl-o` | Open file |
| `ctrl-s` | Save file |
| `ctrl-w` | Close buffer |
| `ctrl-c` / `ctrl-x` | Comment / uncomment line |
| `ctrl-q` | Quit |
| `g s` | Easy Jump to a file in the file panel|
| `alt-h` / `alt-l` | Previous / next file in the file panel |
| `, b` | Switch buffer (buffer manager) |
| `, f` | File explorer: browse directories (`h` parent directory, `l` or `enter` open) |
| `, z` | File finder (fuzzy search for file names) |
| `, h` | File history |
| `, g` | Grep: Search for a string in the current buffer, show matching lines |
| `, a` | Search in files using ack |
| `, r r` | Search and replace |
| `, e` or `:` | Command line |
| `, s a` | Save as |
| `, n b` | New buffer |
| `, c b` | Close buffer |
| `, r v b` | Revert buffer from disk |
| `, M` / `, '` | Add bookmark / list bookmarks |
| `, v` | Auto-indent buffer |
| `, , w` | Toggle two-column view |
| `, w` | Switch between columns |
| `, m h` | Show messages (toggle) |

**Insert mode** (similar to bash or emacs)

| Key | Action |
|---|---|
| `ctrl!` or `esc` | Switch to command mode |
| `ctrl-n` / `ctrl-p` | Move to next / previous line |
| `ctrl-a` / `ctrl-e` | Move to beginning / end of line |
| `ctrl-b` / `ctrl-f` | Move backward / forward one char |
| `alt-b` / `alt-f` | Move backward / forward one word |
| `ctrl-d` | Delete to end of word |
| `ctrl-z` / `ctrl-y` | Undo / redo |
| `ctrl-c` / `ctrl-x` / `ctrl-v` | Copy / cut / paste |
| `shift-<arrow>` | Select |
| `ctrl-l` / `ctrl-g` | Search in buffer / next match |
| `ctrl-space` or `ctrl-h` | Show completions (`tab` / `shift-tab` to choose, `shift!` to accept) |
| `alt-s` | Easy jump |
| `ctrl-s` | Save file |

**Visual mode**

| Key | Action |
|---|---|
| `ctrl!` or `esc` | Exit visual mode |
| `s` | Easy jump: extend the selection to a word's label |
| `tab` / `shift-tab` | Indent / unindent selection |
| `ctrl-c` / `ctrl-x` | Comment / uncomment selection |
| `a y` / `a d` | Copy / delete, appending to the clipboard |
| `g c` / `g s` | Capitalize / swap case |
| `g r` | Reverse selection |
| `g w` | Remove extra spaces |
| `, t b` / `, t i` / `, t l` | Bold / italic / link (hyperplaintext) |

**Browse mode** (enter with `z`)

| Key | Action |
|---|---|
| `h` / `l` | Previous / next buffer in history |
| `q` / `w` | Previous / next edited position |
| `p` / `n` | Previous / next file in the file panel |
| `s` / `d` | Page up / down |
| `e` / `r` | Quarter page up / down |
| `i` / `o` | Start / end of buffer |
| `z` | Center the current line, back to command mode |
| `m` | Run the last recorded macro |
| `c` | Close buffer |
| `j`, `esc`, `enter` or `ctrl!` | Back to command mode |

**Hyperplaintext: hidden markup and command buttons**

`, /` hides the markup of a hyperplaintext (.txt) buffer: `⦁bold⦁` shows as
bold, headings without `◼`, and the text stays editable (the file keeps the marks;
`cnf.hpt.hide_markup = true` hides them in new buffers; each file reopens in its
last mode). `shift!` in Insert mode
opens a picker for the markup characters (`cnf.hpt.insert_chars`).

With the Terminal module on (Settings ▸ Modules), `⟦sh:LABEL|COMMAND|cwd=DIR⟧` is
drawn as a button that runs COMMAND (`cwd=DIR` is optional; `⟦sh!:…⟧` shows only the
output). Click it, or press `enter` on it (easy jump `s` labels buttons too); each
command asks before its first run, `cnf.hpt.trusted_dirs` lists directories that don't. The
command runs in a terminal inside the editor, listed under its file in the file
panel; `ctrl!` makes it interactive (keys go to the program) and back. Copy the
terminal's selection with `y` (`ctrl-shift-c` when interactive) and paste into the
program with `p` (`ctrl-shift-v`), or right-click; the colors are
`cnf.terminal.foreground` / `background` / `palette`. When it
exits, the buffer keeps its output as text, and every run is saved in
`~/.local/share/vimamsa/runs`. `, t e` on a button edits it. Action `term.run` runs
any command this way.

Bindings can be customized in `~/.config/vimamsa/custom.rb`.
For example, to bind ctrl-n to action "create new file":
```ruby
bindkey 'C ctrl-n', 'buf.new'
```

custom.rb is loaded in two phases. The body of the file runs early, before
modules are initialized, so that the settings it makes (cnf.\*) are visible to
them. Modes that are created by modules (e.g. "fexp" for the file selector,
"grep") do not exist yet at that point; bindings for those go in an optional
function `hook_custom_after_init`, which is called after everything is loaded:
```ruby
def hook_custom_after_init
  bindkey 'fexp , x', :my_action
end
```


## Known issues
 - Cursor sometimes vanishes (e.g. when dragging or resizing the window). A manifestation of a GTK bug, fixed in new GTK4 versions ( >= 4.18, in Ubuntu Ubuntu 25.04+). Workaround is to press ctrl key twice.

## Current limitations
 - Linux only
 
Mainly tested with:
 - UTF8, English or Finnish
 - Line endings with "\n"

## History

The name ```vimamsa``` was taken from a Pali language dictionary. It can mean `experiment`, `investigation` or `review`.

This software has been in development since at least 2015. Since 2025, development has been done mainly using AI tools (claude). 

## Design goals and future plans

 - GUI-based instead of focusing on running in terminal
 - Separate key bindings from actions. Should be able to adapt any type of editor keybindings.
 - Compatibility with the most popular vim features
 - More modes than in vim(?) and with flexible customization.
 - Extending with Ruby only.
 - Support for images and other graphical elements
 - Vim-style editing, but hopefully easier to learn.
 - Should have a proper module API. But APIs are often too limited. Should also allow user access to all internal functions and to be able to break stuff.

In future:
 - WYSIWYG -editing (replacing need for LaTeX or Word)
 - All-in-one approach like in Emacs. Email, File management, Terminal, Playing audio. Control everything with vim-bindings.

