# Covers the visual-selection transform envelope (transform_selection,
# convert_selected_text, style_transform) and the line-style helper
# (set_line_style) after they were refactored onto the shared
# transform_visual_selection / apply_style_markers helpers.

class TestTextTransforms < VmaTest
  # Select the whole first word ("hello") in visual mode.
  def select_first_word
    keys("i h e l l o esc")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(4)") # extend selection over "hello"
  end

  def test_upcase
    select_first_word
    act("buf.transform_selection(:upcase)")
    assert_buf("HELLO\n")
    assert_mode(:command)
  end

  def test_swapcase
    keys("i H e L l O esc")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(4)")
    act("buf.transform_selection(:swapcase)")
    assert_buf("hElLo\n")
  end

  def test_reverse
    select_first_word
    act("buf.transform_selection(:reverse)")
    assert_buf("olleh\n")
  end

  def test_no_op_when_not_visual
    keys("i h e l l o esc")
    # Not in visual mode: transform_selection must be a no-op.
    act("buf.transform_selection(:upcase)")
    assert_buf("hello\n")
  end

  # vim-style case operators in the default (vimlike) keymap
  def test_case_operator_word
    keys("i f o o space b a r esc")
    act("buf.set_pos(0)")
    keys("g U w")
    assert_buf("FOO bar\n")
    assert_pos(0, 0)
    keys("w g ~ w")
    assert_buf("FOO BAR\n")
    keys("g u w")
    assert_buf("FOO bar\n")
  end

  def test_case_operator_line
    keys("i f o o space b a r esc")
    keys("g U U")
    assert_buf("FOO BAR\n")
    assert_pos(0, 0)
    keys("g u u")
    assert_buf("foo bar\n")
    keys("g ~ ~")
    assert_buf("FOO BAR\n")
  end

  def test_toggle_case_char
    keys("i a B c esc")
    act("buf.set_pos(0)")
    keys("~ ~")
    assert_buf("Abc\n")
    assert_pos(0, 2)
  end

  def test_visual_case_keys
    select_first_word
    keys("U")
    assert_buf("HELLO\n")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(4)")
    keys("~")
    assert_buf("hello\n")
  end

  def test_style_bold
    select_first_word
    act("buf.style_transform(:bold)")
    assert_buf("⦁hello⦁\n")
  end

  def test_style_italic
    select_first_word
    act("buf.style_transform(:italic)")
    assert_buf("╱hello╱\n")
  end

  def test_style_clear
    keys("i ❙ h i ❙ esc")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(3)")
    act("buf.style_transform(:clear)")
    assert_buf("hi\n")
  end

  def test_line_style_title
    keys("i h e l l o esc")
    act("buf.set_line_style(:title)")
    assert_buf("❙hello❙\n")
  end

  def test_line_style_italic_then_clear
    keys("i h e l l o esc")
    act("buf.set_line_style(:italic)")
    assert_buf("╱hello╱\n")
    act("buf.set_line_style(:clear)")
    assert_buf("hello\n")
  end

  def test_line_style_h2_then_clear
    keys("i h e l l o esc")
    act("buf.set_line_style(:h2)")
    assert_buf("◼◼ hello\n")
    act("buf.set_line_style(:clear)")
    assert_buf("hello\n")
  end

  # Content is set via set_content to avoid auto-indent altering the setup.

  def test_indent_selection_spaces
    act("cnf.tab.to_spaces_default = true")
    act("cnf.tab.width = 2")
    act('buf.set_content("x\naa\nbb\n")')
    act("buf.set_pos(2)") # start of "aa" line
    keys("v")
    act("buf.set_pos(6)") # into the "bb" line
    act("buf.indent_selection")
    assert_buf("x\n  aa\n  bb\n")
  end

  def test_unindent_selection
    act("cnf.tab.to_spaces_default = true")
    act("cnf.tab.width = 2")
    act('buf.set_content("x\n  aa\n  bb\n")')
    act("buf.set_pos(2)") # start of "  aa" line
    keys("v")
    act("buf.set_pos(9)") # into the "  bb" line
    act("buf.unindent_selection")
    assert_buf("x\naa\nbb\n")
  end

  def test_indent_selection_first_line
    act("cnf.tab.to_spaces_default = true")
    act("cnf.tab.width = 2")
    act('buf.set_content("aa\nbb\ncc\n")')
    act("buf.set_pos(1)")
    keys("v")
    act("buf.set_pos(4)") # into the "bb" line
    act("buf.indent_selection")
    assert_buf("  aa\n  bb\ncc\n")
  end

  def test_comment_selection_first_line
    act('buf.set_content("aa\nbb\ncc\n")')
    act("buf.set_pos(1)")
    keys("v")
    act("buf.set_pos(4)") # into the "bb" line
    act("buf.comment_selection")
    assert_buf("// aa\n// bb\ncc\n")
  end

  def test_indent_selection_last_line
    act("cnf.tab.to_spaces_default = true")
    act("cnf.tab.width = 2")
    act('buf.set_content("aa\nbb\n")')
    act("buf.set_pos(3)")
    keys("v")
    act("buf.set_pos(4)")
    act("buf.indent_selection")
    assert_buf("aa\n  bb\n")
  end

  def test_remove_indent_selection
    act('buf.set_content("x\n      aa\n\t\t  bb\n   \n cc\n    dd\n")')
    act("buf.set_pos(5)") # inside the indentation of "aa"
    keys("v")
    act("buf.set_pos(23)") # into the " cc" line
    keys("g i")
    assert_buf("x\naa\nbb\n\ncc\n    dd\n")
    assert_mode(:visual)
    assert_eq(buf.get_current_selection, "aa\nbb\n\nc")
  end

  def test_remove_indent_selection_partial_first_line
    # The whole indent goes, also when the selection starts after it
    act('buf.set_content("    aa bb\n    cc\n")')
    act("buf.set_pos(7)")
    keys("v")
    act("buf.set_pos(15)")
    keys("g i")
    assert_buf("aa bb\ncc\n")
  end

  def test_remove_indent_selection_single_line
    act('buf.set_content("  aa\n  bb\n")')
    act("buf.set_pos(3)")
    keys("v")
    keys("g i")
    assert_buf("aa\n  bb\n")
  end

  # g I removes only the smallest indent among the selected non-blank lines,
  # keeping relative indentation; lines outside the selection are untouched.
  def test_remove_common_indent_selection
    act('buf.set_content("x\n    aa\n      bb\n  \n    cc\n  dd\n")')
    act("buf.set_pos(2)")  # "aa" line
    keys("v")
    act("buf.set_pos(23)") # into the "cc" line
    keys("g I")
    assert_buf("x\naa\n  bb\n\ncc\n  dd\n")
    assert_mode(:visual)
  end

  def test_remove_common_indent_tabs
    act('buf.set_content("\t\taa\n\tbb\n")')
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(5)")
    keys("g I")
    assert_buf("\taa\nbb\n")
  end

  def test_remove_common_indent_noop_when_some_line_unindented
    act('buf.set_content("  aa\nbb\n")')
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(6)")
    keys("g I")
    assert_buf("  aa\nbb\n")
  end

  def test_remove_common_indent_current_line
    act('buf.set_content("x\n   aa\n")')
    act("buf.set_pos(5)")
    keys("g I")
    assert_buf("x\naa\n")
  end

  # Outside visual mode g i works on the current line only; the cursor keeps
  # its character.
  def test_remove_indent_current_line
    act('buf.set_content("  aa\n \t bb cc\n  dd\n")')
    act("buf.set_pos(9)") # the "c" of "cc"
    keys("g i")
    assert_buf("  aa\nbb cc\n  dd\n")
    assert_mode(:command)
    assert_eq(6, buf.pos)
  end

  def test_remove_indent_current_line_cursor_in_indent
    act('buf.set_content("x\n    aa\n")')
    act("buf.set_pos(3)") # inside the indentation
    keys("g i")
    assert_buf("x\naa\n")
    assert_eq(2, buf.pos)
  end

  def test_remove_indent_current_line_last_and_unindented
    act('buf.set_content("aa\n  bb\n")')
    act("buf.set_pos(1)")
    keys("g i")                 # no indent: unchanged
    assert_buf("aa\n  bb\n")
    act("buf.set_pos(5)")
    keys("g i")                 # last line
    assert_buf("aa\nbb\n")
  end

  def test_converter_on_selection
    keys("i b space a space c esc")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(4)")
    act("buf.convert_selected_text(:sortwords)")
    assert_buf("a b c\n")
    assert_mode(:command)
  end

  # Not in visual mode: converter runs on the current line only
  def test_converter_on_current_line
    act("buf.insert_txt(\"x\\nb a c\\ny\")")
    act("buf.set_pos(3)")
    act("buf.convert_selected_text(:sortwords)")
    assert_buf("x\na b c\ny\n")
  end

  # Converter result ending in a newline doesn't add a blank line
  def test_converter_on_current_line_trailing_newline
    act("buf.insert_txt(\"x\\n  a  \\ny\")")
    act("buf.set_pos(3)")
    act("buf.convert_selected_text(:joinlines)")
    assert_buf("x\na\ny\n")
  end

  def test_converter_on_empty_line
    act("buf.insert_txt(\"x\\n\\ny\")")
    act("buf.set_pos(2)")
    act("buf.convert_selected_text(:sortwords)")
    assert_buf("x\n\ny\n")
  end

  def test_remove_extra_spaces_current_line
    act("buf.insert_txt(\"x  y\\n  a   b\\tc  \\nz  w\")")
    act("buf.set_pos(6)")
    keys("g w")
    assert_buf("x  y\n  a b c\nz  w\n")
  end

  def test_remove_extra_spaces_selection
    act("buf.insert_txt(\"a  b\\nc   d  \\ne  f\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(11)") # through the trailing spaces of line 2
    keys("g w")
    assert_buf("a b\nc d\ne  f\n")
    assert_mode(:command)
  end

  # sel.convert.remove_empty_lines: empty and blank lines in the selection go,
  # the rest (and the lines outside it) stay
  def test_remove_empty_lines_selection
    act("buf.insert_txt(\"a\\n\\nb\\n   \\nc\\n\\nd\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(10)") # through the line end after c
    act("sel.convert.remove_empty_lines")
    assert_buf("a\nb\nc\n\nd\n")
  end

  # V , J <char>: join the selected lines with <char>; lines are stripped and
  # empty ones dropped, as with V J
  def test_join_with_char
    act("buf.insert_txt(\"a\\n b \\n\\nc\\nd\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(7)") # on c
    keys(", J ,")
    assert_buf("a,b,c\nd\n")
    assert_mode(:command)
  end

  # A selection through a line end keeps that newline
  def test_join_with_char_keeps_last_newline
    act("buf.insert_txt(\"x\\ny\\nz\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(3)") # the line end after y
    keys(", J ;")
    assert_buf("x;y\nz\n")
  end

  # , J " makes a quoted comma list; quotes inside a line are escaped
  def test_join_quoted_list
    act("buf.insert_txt(\"line 1\\n say \\\"hi\\\"\\nline 3\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(buf.line_ends[2] - 1)") # the last char of line 3
    keys(", J \"")
    assert_buf("\"line 1\", \"say \\\"hi\\\"\", \"line 3\"\n")
  end

  # V , S <char>: the inverse of , J — split the selection into lines at <char>,
  # pieces stripped and empty ones dropped
  def test_split_with_char
    act("buf.insert_txt(\"a, b,,c\\nd\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(6)") # on c
    keys(", S ,")
    assert_buf("a\nb\nc\nd\n")
    assert_mode(:command)
  end

  # , S " takes the strings out of a quoted list, undoing the escapes of , J "
  def test_split_quoted_list
    act("buf.insert_txt(\"\\\"line 1\\\", \\\"say \\\\\\\"hi\\\\\\\"\\\"\\nz\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(buf.line_ends[0] - 1)") # the closing quote
    keys(", S \"")
    assert_buf("line 1\nsay \"hi\"\nz\n")
  end

  # Sort / reverse keep a selection's trailing line end, and add none
  def test_sort_and_reverse_keep_trailing_newline
    assert_eq "a\nb\n", vma.apply_conv(:sortlines, "b\na\n")
    assert_eq "a\nb", vma.apply_conv(:sortlines, "b\na")
    assert_eq "a\nb\n", vma.apply_conv(:reverse_lines, "b\na\n")
    assert_eq "a\nb", vma.apply_conv(:reverse_lines, "b\na")
  end

  # Space can be the <char> too: the key arrives as "space"
  def test_join_with_space
    act("buf.insert_txt(\"a\\n b \\nc\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(6)") # on c
    keys(", J space")
    assert_buf("a b c\n")
  end

  # , S space splits at any run of whitespace
  def test_split_with_space
    act("buf.insert_txt(\"a  b\\tc d\")")
    act("buf.set_pos(0)")
    keys("v")
    act("buf.set_pos(7)") # on d
    keys(", S space")
    assert_buf("a\nb\nc\nd\n")
  end
end
