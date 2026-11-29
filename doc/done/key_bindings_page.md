# An organized "Show key bindings" page

Done 2026-11-21 (binding records and categories, the page layout, descriptions with
the action renames, `doc/done/action_names.md`), and the operator / motion /
text-object table with the Vim operator layer (`2f4a6bc`). Code:
`lib/vimamsa/key_bindings_report.rb`, `KeyBindingTree#bindings`. Tests:
`tests/test_key_categories.rb`. Help ▸ Show key bindings (`help.keys`, vimlike
`, ; s k`).

## Why

The page dumped raw lines such as `[C] d i <char> : buf.text_object_op(:delete,
<char>, :i)`, sorted alphabetically by the whole `[Mode] keys` string. Its sections
were hardcoded to vimlike's keywords, so with the vim or notepad keymap almost every
binding landed in "Others", and vimlike's `core` section was one bucket of about 205
bindings.

## How it works

- **Binding records:** `KeyBindingTree#bindings` returns
  `{ mode:, keys:, action:, keywords:, desc: }` in definition order (`State#seq`, set
  by `bindkey`), including actions on nodes that also have longer bindings.
  `get_by_keywords` is built on it.
- **Categories** (`KEY_CATEGORIES`, in page order: motion, search, insert, edit,
  textobj, case, visual, undo, marks, macro, file, buffer, view, grep, code, hpt, app,
  help, modules, minor modes, debug, custom, internal). `key_binding_category` takes,
  in order: a minor mode, the namespace of the bound action (`ACTION_NS_CATEGORY`), a
  `cat:<id>` keyword, the `module:<name>` / `custom` context, the major mode, and the
  older section words. The context comes from `KeyBindingTree#with_keywords`, which
  wraps module inits and the places `custom.rb` runs, so module and user bindings
  need no tags.
- **Layout** (`key_bindings_page`, `key_bindings_section`):
  - the header names the keymap
  - Basics first: `BASIC_ACTIONS` with the keys the active keymap binds them to
  - in each category, rows in definition order, grouped under mode subheadings
    (`◼◼ Command, Visual`); the same keys and description in several modes become
    one row, and keys of a group with the same description are merged (`y y / Y`)
  - keys and descriptions in aligned columns
  - conditions as text through `KEY_CONDITIONS` (`(with a count)`), others as
    `(if <rule>)`
- **Descriptions:** every binding runs a named action with a description.
- **Templates:** `<char>` bindings show the placeholder and name it in the
  description (`d f <char>  Delete up to the next <char>`). The key sets of the
  operator layer get their own section, "Operators, motions and text objects"
  (`key_bindings_sets_section`): each `<op>`, `<motion>` and `<textobj>` key with
  what it means, and the list of text objects.

## Tests

Every binding of vimlike, vim and notepad has a category (a new binding without one
fails); the section and page layout (`test_section_layout`, `test_page_layout`).
