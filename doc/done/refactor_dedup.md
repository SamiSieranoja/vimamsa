# Deduplication refactor

Done 2026-07 (`ed59075` tier 1, `d8fd1e2` tier 2, `6471f95`..`27e1a37` tier 3,
`861090e` tier 4). Tier 5 was not done. Continued by `doc/unused_code_plan.md`.

Repeated code found by a duplicate-block scan and a file-by-file read, removed in
tiers from pure deletions to shared helpers, one commit per tier with the suite run
after each:

1. **Dead or duplicate code deleted:** a second `Clipboard` class in `editor.rb`,
   the unreachable body of `KeyBindingTree#to_s`, an unreachable copy of the fuzzy
   filter in `file_finder.rb`, the pass-through `open_existing_file`.
2. **Existing helpers used:** `get_repeat_num` in `delete_line` and `copy_line`, the
   `margin=` helpers in `gui_form_generator.rb`.
3. **Helpers inside one file:** `transform_visual_selection { |txt| … }` for the
   selection transforms and styles, a shared line-range helper for indent and
   unindent, `request_document_symbols` in the LSP code, one git-root lookup in
   `diff_buffer.rb`.
4. **GUI helpers** next to `set_margin_all` in `gui_dialog.rb`: the TreeView in a
   ScrolledWindow used by the panels and settings, the modal window setup, the
   Return / Escape key controller, the side panel show / hide code in `gui.rb`.

Tier 5, sharing the identical blocks of the vim and vimlike keymaps in one file, was
skipped. The Vim bindings both keymaps use have since moved to
`key_bindings_vim_core.rb`.
