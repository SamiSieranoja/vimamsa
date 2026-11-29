# Plan: better Vim compatibility

Goal: someone who knows Vim can start using Vimamsa without relearning basic editing.

Done so far (`doc/done/vim_compatibility.md`): one shared table of Vim bindings that
the `vim` keymap binds in full and `vimlike` binds where it doesn't conflict, the
generated conflict report, the operator + motion layer with counts, text objects,
registers, `.` and Insert-session undo, and tests against real Vim. Act next on
step 1.

Each new binding goes into `VIM_BINDINGS` (`key_bindings_vim_core.rb`) or the key
sets (`vim_operators.rb`), so vimlike gets it too unless it conflicts. Each step
regenerates `doc/vimlike_vim_conflicts.md` and updates `missing_vim_bindings.md` and
the header comment of `key_bindings_vim.rb`. Where there's a choice, new vimlike
bindings avoid alt- and ctrl- chords. Each binding needs a test (`keys(...)` +
`assert_buf`), checked against real Vim where possible.

## Steps, in priority order

### 1. Missing motions

Added to the `:motion` key set, they work after every operator too:
- `ge` / `gE`
- `,` (`;` exists: `jump.char.repeat`)
- `%`
- `{` / `}`, `(` / `)`
- `H` / `L` (`M` is taken in vimlike)
- `?` (search backward), `#` (the word under the cursor, backward; check `*`)
- half-page `ctrl-d` / `ctrl-u` (now a full page), `ctrl-e` / `ctrl-y`, `zt` `zb`
  (`zz` exists in the vim keymap; vimlike's `z` is browse mode)

Also count commands to check or add:
- `>>` / `<<` with counts (Visual `>` / `<` exist)
- `ctrl-x` (decrement; vimlike's `C ctrl-x` uncomments)
- `3 r x`, `3 p` and `J` / `gJ` with counts apply the count as Vim does
- the operators `=` and `gq`

### 2. Visual modes

- Linewise `V` and blockwise `ctrl-v`. Block mode needs `I` / `A` for inserting text
  on many lines at once.
- `o` (go to the other end of the selection) and `gv` (select the last area again).
- Visual mode applies operators through the operator layer (`V>`, `vgU`).
- `.` for Visual-mode changes.

In vimlike, `V` and `ctrl-v` already have other uses, so they're conflicts. The modes
are still shared code, and vimlike can reach them through other keys.

### 3. Ex commands

Only the few Ex commands people type every day, not Vim's command language. Extend
`lib/vimamsa/gui_command_line.rb`, which handles `:w :q :wq :e :42 :! :reg :intro`:

- `:s/pat/rep/flags` first, with a range: `%`, `.`, `$`, `N,M`, `'<,'>` (default: the
  current line). The pattern is a Ruby regex, as in the editor's other searches;
  the replacement uses `gsub` syntax (`\1`, `\k<name>`, `\0`); flags `g` and `i`.
  Build it as one changeset, as whole-buffer search and replace already is
  (`replace_all_changeset`, `search_replace.rb`), so it's one undo step and keeps
  marks.
- `:noh`, `:x`, `:wa`, `:qa`, `:bn`, `:bp`, `:bd`.
- `:set` for a few options mapped onto `cnf`: `ts`, `sw`, `et`, `nu`, `wrap`.

Not planned: `:b N`, `:<range>d` / `y` / `>`, `:g` / `:v`, more `:set` options. A
command that looks like an Ex command (one word, an optional range), isn't supported
and also fails as Ruby gets "Ex command `:xyz` is not supported" instead of a Ruby
error. Vim commands are tried first, Ruby only when nothing matches.

### 4. Smaller habits

- A real jumplist: `ctrl-o` / `ctrl-i` and ``` `` ```.
- `gi`, `gJ`.
- Insert mode: `ctrl-w`, `ctrl-u`, `ctrl-o {cmd}`.
- `esc` moves the cursor one character left, as in Vim (vim keymap).
- Registers: `".`, `"%`, `":`, `"/` and the expression register; Visual-mode put
  replacing the selection from a register; `"1p...` stepping through the numbered
  registers.
- `cw` and the text typed after it as one undo step (they're two).

## Supporting work

### Differential tests against real Vim, for everything

Text objects, the operator layer and the vim keymap's oracle already run against
real Vim (`tests/support/real_vim.rb`). A general table of
`(start text, cursor, keys)` cases run in both keymaps would cover the rest: every
case with the `vim` keymap, and with `vimlike` except for keys in the conflict list,
which proves the shared bindings behave the same in both.

### Onboarding

- **First run:** ask whether to use "Vim keys" or "Vimamsa keys". Today a Vim user
  has to find the keymap setting. (Help ▸ Vimamsa for Vim users, from the
  introduction page, already lists the differences.)
- **Optional:** read simple mappings (`nnoremap`, `inoremap`, `vnoremap` lines only)
  from `~/.vimrc`, or from a vimrc in the config dir, so personal mappings carry
  over.

### Investigate: switching keymap without restart

The keymap (`cnf.keybindings.scheme`) is read once in `Editor#start`, and changing it
needs a restart. Find out whether switching at runtime (Settings, or
`:set keymap=vim`) is feasible:
- **Rebuilding the tree:** every binding made after the keymap file must be added
  again: modules, minor modes (file manager, grep, buffer manager, bookmarks, diff
  view) and both phases of `custom.rb`. They're `bindkey` calls run once at
  startup; they'd need to be replayable (record each `bindkey` with its origin, or a
  `bind_keys` hook per module). `KeyBindingTree#with_keywords` already tracks where a
  binding comes from.
- **Actions:** keymap files register actions and define helper methods with the
  same names in both keymaps; leftovers and redefinitions would need namespacing or
  unregistering.
- **Side effects:** keymap files set `cnf.mode.*` cursor colors, overwriting the
  user's.
- **Live state:** the current mode, a half-typed sequence, a pending count, macro
  recording, minor modes on open buffers and `vma.kbd` listeners point into the old
  tree, so the switch must happen from a clean state.
- **Caches:** menu labels (`act_bindings`), the key bindings page and the conflict
  report must be rebuilt.
- **Macros** are key sequences, so they mean something else in the other keymap.

The sandbox loader of the conflict report (it loads a keymap file into a separate
tree and restores what it touches) shows which side effects exist. The outcome is a
short note: feasible as is, feasible after a refactor (say which), or keep the
restart.

## Order of work

1. Missing motions and count commands.
2. `V` and `ctrl-v`.
3. `:s` with ranges, then the few other Ex commands.
4. Onboarding: the first-run question.
5. The smaller habits and `.vimrc` import.
6. The keymap-switch investigation (any time).
