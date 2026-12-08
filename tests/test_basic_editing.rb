class TestBasicEditing < VmaTest
  def test_insert_text
    act 'buf.insert_txt("hello")'
    assert_buf "hello\n"
  end

  def test_delete_char_forward
    act 'buf.insert_txt("abcde")'
    act "move.buf.start"
    act "edit.delete.char"
    act "edit.delete.char"
    assert_buf "cde\n"
  end

  def test_delete_backward
    act 'buf.insert_txt("abcde")'
    act "buf.delete(BACKWARD_CHAR)"
    act "buf.delete(BACKWARD_CHAR)"
    assert_buf "abc\n"
  end

  def test_select_all_action
    act 'buf.insert_txt("hello\nworld")'
    act "sel.all"
    assert vma.buf.selection_active?, "select_all should activate selection"
    assert_eq 0, vma.buf.get_visual_mode_range.begin
    assert_eq vma.buf.size - 1, vma.buf.get_visual_mode_range.end
    act "sel.copy"
    assert_eq "hello\nworld\n", vma.clipboard.get
  end

  # v o (vim): the cursor goes to the other end; the selection stays and
  # grows from there
  def test_visual_o_other_end
    act 'buf.insert_txt("one two three")'
    vma.buf.set_pos(4)
    keys "v e"
    assert_eq 4..6, vma.buf.get_visual_mode_range
    keys "o"
    assert_mode :visual
    assert_pos 0, 4
    assert_eq 4..6, vma.buf.get_visual_mode_range
    keys "h"
    assert_eq 3..6, vma.buf.get_visual_mode_range
    keys "o"
    assert_pos 0, 6
    keys "l y"
    assert_eq " two ", vma.clipboard.get
  end

  def test_undo_redo
    act 'buf.insert_txt("hello")'
    assert_buf "hello\n"
    act "undo.last"
    assert_buf "\n"
    act "undo.redo"
    assert_buf "hello\n"
  end

  def test_new_line
    act 'buf.insert_txt("first")'
    act 'buf.insert_txt("\n")'
    act 'buf.insert_txt("second")'
    assert_buf "first\nsecond\n"
  end

  def test_jump_start_end
    act 'buf.insert_txt("hello")'
    act "move.buf.start"
    assert_pos 0, 0
    act "move.buf.end"
    assert_pos 0, 5
  end

  def test_copy_paste
    #Note: Buffer contains a single "\n" by default
    act 'buf.insert_txt("hello\n")'
    act "move.buf.start"
    act "edit.line.copy"
    act "move.buf.end"
    act "edit.paste.after"
    assert_buf "hello\n\nhello\n"
  end

  def test_delete_line
    act 'buf.insert_txt("first\n")'
    act 'buf.insert_txt("second")'
    act "move.buf.start"
    act "edit.delete.line"
    assert_buf "second\n"
  end
end

class TestKeySequences < VmaTest
  def test_insert_mode_via_keys
    # 'i' enters insert mode in command mode
    keys "i"
    assert_mode :insert
    keys "esc"
    assert_mode :command
  end

  def test_type_and_escape
    keys "i"
    # Type individual characters
    "hello".each_char { |c| keys c }
    keys "esc"
    assert_buf "hello\n"
    assert_mode :command
  end

  # Insert mode: shift-down selects, leaving insert mode clears the selection
  # (in the buffer and in the view)
  def test_insert_selection_cleared_on_leaving_insert
    act 'buf.insert_txt("one\ntwo\nthree")'
    act "move.buf.start"
    keys "i shift-down"
    redraw_view
    assert_mode :insert
    assert vma.buf.selection_active?, "shift-down should select"
    assert vma.buf.view.buffer.has_selection?, "view should show the selection"
    keys "esc"
    redraw_view
    assert_mode :command
    assert !vma.buf.selection_active?, "selection still active after leaving insert mode"
    assert !vma.buf.visual_mode?, "still in visual state after leaving insert mode"
    assert !vma.buf.view.buffer.has_selection?, "view still shows the selection"
  end

  # What a real key press does after the key bindings (handle_key_event in
  # gui_sourceview.rb), which keys() skips
  def redraw_view
    vma.buf.view.handle_deltas
    vma.buf.view.draw_cursor
    drain_idle
  end
end

class TestDeleteFindChar < VmaTest
  def test_df_char
    act 'buf.insert_txt("foo bar baz")'
    act "move.buf.start"
    keys "d f a"
    assert_buf "r baz\n"
  end

  def test_dF_char
    act 'buf.insert_txt("foo bar baz")'
    act "move.buf.start"
    act "buf.set_pos(10)" # on the final 'z'
    keys "d F a"
    assert_buf "foo bar bz\n"
  end

  def test_df_not_on_line_is_noop
    act 'buf.insert_txt("foo\nbar")'
    act "move.buf.start"
    keys "d f b"
    assert_buf "foo\nbar\n"
  end
end

# Auto-indent on Enter copies the indent of the text before the cursor; the
# rest of the line, its indent included, moves down as it is
class TestEnterIndent < VmaTest
  def enter_times(text, pos, n)
    buf.set_content(text)
    buf.set_pos(pos)
    act "mode.insert"
    keys(Array.new(n, "enter").join(" "))
    act "mode.prev"
  end

  def test_enter_at_start_of_indented_line_adds_no_indent
    enter_times("SDSFSDF\n     \n", 8, 3)
    assert_buf "SDSFSDF\n\n\n\n     \n"
  end

  def test_enter_at_end_of_indented_line_indents
    enter_times("x\n    abc\n", 9, 1)
    assert_buf "x\n    abc\n    \n"
  end

  def test_enter_inside_the_indent_keeps_its_width
    enter_times("x\n    abc\n", 4, 1) # two spaces before the cursor, two after
    assert_buf "x\n  \n    abc\n"
  end
end
