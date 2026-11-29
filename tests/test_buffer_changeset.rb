# The buffer applies its edits as changesets: Buffer#change / #add_change,
# undo and redo of a changeset with several edits, the GTK view kept in sync,
# delete_chars / insert_chars, and whole-text changes (reload, search and
# replace) as one changeset.
class TestBufferChangeset < VmaTest
  def drain_idle
    super
    vma.buf.view.handle_deltas if vma.buf&.view
  end

  def setup_text(s)
    buf.set_content(s)
    buf.set_pos(0)
    drain_idle
  end

  def assert_gtk_sync
    assert_eq buf.to_s, buf.view.buffer.text, "GTK view differs from the buffer"
  end

  def newline_positions(s)
    out = []
    s.each_char.with_index { |c, i| out << i if c == "\n" }
    out
  end

  def assert_line_ends
    assert_eq newline_positions(buf.to_s), buf.line_ends.to_a, "line ends"
  end

  def test_change_with_several_edits_is_one_undo_step
    setup_text("hello world\nsecond ä line\n")
    buf.new_undo_group
    cs = buf.change { |c| c.retain(6).delete("world").insert("there!").retain(8).delete(1).insert("Ö") }
    assert cs, "change was refused"
    drain_idle
    assert_buf "hello there!\nsecond Ö line\n"
    assert_gtk_sync
    assert_line_ends

    buf.undo
    drain_idle
    assert_buf "hello world\nsecond ä line\n"
    assert_gtk_sync
    assert_line_ends

    buf.redo
    drain_idle
    assert_buf "hello there!\nsecond Ö line\n"
    assert_gtk_sync
  end

  def test_multiline_edits_keep_line_ends
    setup_text("a\nb\nc\nd\n")
    buf.change { |c| c.retain(2).delete("b\nc\n").insert("X\nY\nZ\n").retain(1).insert("\n\n") }
    drain_idle
    assert_buf "a\nX\nY\nZ\nd\n\n\n"
    assert_line_ends
    assert_gtk_sync
  end

  def test_marks_follow_the_edits
    setup_text("one two three\n")
    buf.marks["a"] = 8 # "three"
    buf.change { |c| c.insert("zero ").retain(4).delete("two ") }
    assert_eq "three", buf[buf.marks["a"], 5]
  end

  def test_stale_changeset_refused
    setup_text("abc\n")
    cs = ChangeSet.insert(1, "X")
    cs.version = buf.instance_variable_get(:@version) - 1
    assert_eq nil, buf.add_change(cs)
    assert_buf "abc\n"
  end

  def test_changeset_for_other_text_refused
    setup_text("abc\n")
    assert_eq nil, buf.add_change(ChangeSet.replace(0, "xyz", "Q"))
    assert_eq nil, buf.add_change(ChangeSet.delete(2, 10))
    assert_buf "abc\n"
    drain_idle
    assert_gtk_sync
  end

  def test_delete_and_insert_chars
    setup_text("abcdef\n")
    cs = buf.delete_chars(1, 2)
    assert_eq ChangeSet.delete(1, "bc"), cs
    buf.insert_chars(0, "XY")
    # A delete past the end is cut at the end (the final "\n" comes back)
    buf.delete_chars(5, 100)
    # Positions outside the text do nothing
    assert_eq nil, buf.delete_chars(-1, 1)
    assert_eq nil, buf.insert_chars(buf.size + 1, "Q")
    drain_idle
    assert_buf "XYade\n"
    assert_gtk_sync
  end

  def test_read_only_refuses
    setup_text("abc\n")
    buf.instance_variable_set(:@read_only, true)
    assert_eq nil, buf.change { |c| c.insert("X") }
    assert_buf "abc\n"
  ensure
    buf.instance_variable_set(:@read_only, false)
  end

  # A mark inside deleted text moves to where the text was (it used to move
  # back by the whole deleted length, before the start of the deletion)
  def test_mark_inside_deleted_text
    setup_text("0123456789\n")
    buf.marks["a"] = 6
    buf.marks["b"] = 9
    assert buf.change { |c| c.retain(5).delete("5678") }, "change was refused"
    assert_eq 5, buf.marks["a"]
    assert_eq 5, buf.marks["b"]
    assert_eq "9", buf[buf.marks["b"]]
  end

  # A mark where text is inserted keeps its number (bookmarks rely on it)
  def test_mark_at_insert_keeps_its_number
    setup_text("ab\ncd\n")
    buf.marks["a"] = 3
    buf.change { |c| c.retain(3).insert("new\n") }
    assert_eq 3, buf.marks["a"]
  end

  # update_content (used by auto-format) keeps the cursor on its character
  def test_update_content_keeps_cursor_on_its_text
    setup_text("def f\nx = 1\nend\n")
    buf.set_pos(buf.to_s.index("1"))
    buf.update_content("def f\n  x = 1\nend\n")
    drain_idle
    assert_buf "def f\n  x = 1\nend\n"
    assert_eq "1", buf[buf.pos]
    assert_gtk_sync
  end
  # Search and replace over the whole buffer is one change: one undo step,
  # and marks and the cursor stay on their text
  def test_replace_all_is_one_change
    text = "foo bar foo\nbaz foo\n"
    setup_text(text)
    buf.marks["a"] = text.index("baz")
    buf.set_pos(text.index("bar"))
    buf.new_undo_group
    buf_replace("foo", "quux")
    drain_idle
    assert_buf text.gsub("foo", "quux")
    assert_gtk_sync
    assert_eq "baz", buf[buf.marks["a"], 3]
    assert_eq "bar", buf[buf.pos, 3]
    buf.undo
    drain_idle
    assert_buf text
    assert_gtk_sync
  end

  def test_replace_all_changeset_matches_gsub
    ["", "a", "aaa", "abcabc", "xäx\näx"].each do |s|
      [["a", "b"], ["ab", ""], ["x", "\\0\\0"], ["ä", "Ö"], ["nope", "q"]].each do |from, to|
        cs = replace_all_changeset(s, from, to)
        assert_eq s.gsub(from, to), cs.apply(s), "#{s.inspect} #{from.inspect} -> #{to.inspect}"
      end
    end
  end
end
