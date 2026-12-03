# Tests for vim-style marker folds ({{{ ... }}}) — see lib/vimamsa/fold.rb.
# Enter on a fold-start / placeholder line toggles the fold; the folded body is
# extracted from the buffer and re-inflated for any disk write.

class TestFold < VmaTest

  BLOCK = "{{{ Title\nline a\nline b\n}}}\n"
  COLLAPSED = "{{{ Title  ⟨4 lines⟩\n"

  # Seed the buffer with `text` and park the cursor on line 0, command mode.
  # The fresh test buffer is already "\n", so chomp `text`'s trailing newline to
  # avoid a doubled final blank line.
  def seed(text)
    act "buf.insert_txt(#{text.chomp.inspect})"
    act "buf.set_pos(0)"
  end

  def test_close_collapses_block
    seed(BLOCK)
    keys("enter")               # Enter on the {{{ line closes the fold
    assert_buf COLLAPSED
  end

  def test_open_restores_block_exactly
    seed(BLOCK)
    keys("enter")               # close
    assert_buf COLLAPSED
    keys("enter")               # Enter on the placeholder re-opens it
    assert_buf BLOCK            # byte-exact round-trip
  end

  # The core Approach-B correctness guarantee: while collapsed, the on-disk
  # serialisation must still be the fully expanded text.
  def test_content_for_disk_is_inflated_while_closed
    seed(BLOCK)
    keys("enter")
    assert_buf COLLAPSED
    assert_eq BLOCK, vma.buf.content_for_disk
  end

  # Folding must not clobber the clipboard (a changeset, not delete_range).
  def test_close_does_not_touch_clipboard
    seed(BLOCK)
    before = vma.clipboard.get()
    keys("enter")
    assert_eq before, vma.clipboard.get()
  end

  # A single undo reverses a close.
  def test_undo_reverses_close
    seed(BLOCK)
    keys("enter")
    assert_buf COLLAPSED
    act "undo.last"
    assert_buf BLOCK
  end

  # Enter on an ordinary (non-fold) line does not consume the key as a fold
  # toggle — the buffer text is unchanged by the toggle path.
  def test_enter_on_plain_line_is_not_a_fold
    seed("hello\nworld\n")
    act "buf.set_pos(0)"        # line 0 = "hello", not a fold marker
    keys("enter")
    # fold_toggle_at returns false; buffer text is not collapsed.
    assert_eq false, vma.buf.fold_toggle_at(0)
    assert_buf "hello\nworld\n"
  end

  # cnf.fold.start_closed (default): content set via set_content — the path all
  # file loads and reverts go through — arrives with every fold collapsed, with
  # no undo history for the collapse, and still serialises fully expanded.
  def test_start_closed_collapses_on_load
    act "buf.set_content(#{("before\n" + BLOCK + "after\n").inspect})"
    assert_buf "before\n#{COLLAPSED}after\n"
    assert_eq "before\n#{BLOCK}after\n", vma.buf.content_for_disk
    act "buf.set_pos(#{"before\n".size})"
    keys("enter")               # placeholder opens like a manually closed fold
    assert_buf "before\n#{BLOCK}after\n"
  end

  def test_start_closed_collapses_multiple_blocks
    act "buf.set_content(#{(BLOCK + "mid\n" + "{{{\nx\n}}}\n").inspect})"
    assert_buf "#{COLLAPSED}mid\n{{{  ⟨3 lines⟩\n"
    assert_eq "#{BLOCK}mid\n{{{\nx\n}}}\n", vma.buf.content_for_disk
  end

  # An unbalanced {{{ line (no matching }}}) is left as plain text at load.
  def test_start_closed_leaves_unbalanced_marker_alone
    act "buf.set_content(#{"{{{ dangling\nrest\n".inspect})"
    assert_buf "{{{ dangling\nrest\n"
  end

  def test_start_closed_disabled_keeps_expanded
    act "cnf.fold.start_closed = false"
    act "buf.set_content(#{BLOCK.inspect})"
    assert_buf BLOCK
  ensure
    act "cnf.fold.start_closed = true"
  end

  def test_enter_on_end_marker_closes_the_fold
    seed(BLOCK)
    act "buf.set_pos(#{BLOCK.index("}}}")})"
    keys("enter")               # Enter on the }}} line closes its fold
    assert_buf COLLAPSED
  end

  # The }}} of a nested fold closes the inner fold, the outer }}} the outer one.
  def test_enter_on_nested_end_markers
    nested = "{{{ outer\na\n{{{ inner\nb\n}}}\nc\n}}}\n"
    seed(nested)
    act "buf.set_pos(#{nested.index("}}}")})"
    keys("enter")
    assert_buf "{{{ outer\na\n{{{ inner  ⟨3 lines⟩\nc\n}}}\n"
    keys("enter")               # on the inner placeholder: open it again
    assert_buf nested
    act "buf.set_pos(#{nested.rindex("}}}")})"
    keys("enter")
    assert_eq "{{{ outer  ⟨7 lines⟩\n", vma.buf.to_s
    assert_eq nested, vma.buf.content_for_disk
  end

  # A closed inner fold's placeholder line starts with {{{ but is no marker:
  # the outer fold is matched correctly, and refused while the inner is closed.
  def test_outer_fold_with_inner_closed_is_refused
    nested = "{{{ outer\na\n{{{ inner\nb\n}}}\nc\n}}}\n"
    seed(nested)
    act "buf.set_pos(#{nested.index("{{{ inner")})"
    keys("enter")
    closed_inner = vma.buf.to_s
    act "buf.set_pos(0)"
    keys("enter")
    assert_buf closed_inner
    act "buf.set_pos(#{closed_inner.rindex("}}}")})"
    keys("enter")
    assert_buf closed_inner
    assert_eq nested, vma.buf.content_for_disk
  end

  # A }}} without a matching {{{ is plain text.
  def test_enter_on_unbalanced_end_marker_is_not_a_fold
    seed("x\n}}}\n")
    act "buf.set_pos(2)"
    keys("enter")
    assert_buf "x\n}}}\n"
  end

  # A fold containing a nested fold collapses to one line and round-trips.
  def test_nested_fold_round_trip
    nested = "{{{ outer\na\n{{{ inner\nb\n}}}\nc\n}}}\n"
    seed(nested)
    keys("enter")               # close outer
    assert_eq "{{{ outer  ⟨7 lines⟩\n", vma.buf.to_s
    assert_eq nested, vma.buf.content_for_disk
    keys("enter")               # open outer
    assert_buf nested
  end
  # Undoing an open closes the fold again, as a fold: the placeholder must not
  # become plain text (it would be saved into the file)
  def test_undo_reverses_open
    seed(BLOCK)
    keys("enter")                # close
    keys("enter")                # open
    assert_buf BLOCK
    act "undo.last"              # the fold is closed again
    assert_buf COLLAPSED
    assert_eq BLOCK, vma.buf.content_for_disk
    keys("enter")                # and still opens like a fold
    assert_buf BLOCK
  end

  def test_undo_of_close_drops_the_fold
    seed(BLOCK)
    keys("enter")                # close
    act "undo.last"
    assert_buf BLOCK
    assert_eq BLOCK, vma.buf.content_for_disk, "no fold left to expand"
    keys("enter")                # the {{{ line closes it again
    assert_buf COLLAPSED
  end

  def test_redo_of_fold_steps
    seed(BLOCK)
    keys("enter")                # close
    keys("enter")                # open
    act "undo.last"              # closed
    act "undo.last"              # open (the close undone)
    assert_buf BLOCK
    act "undo.redo"              # closed again
    assert_buf COLLAPSED
    assert_eq BLOCK, vma.buf.content_for_disk
    act "undo.redo"              # open again
    assert_buf BLOCK
    assert_eq BLOCK, vma.buf.content_for_disk
  end

  # Saving after undoing an open writes the block, not the placeholder
  def test_save_after_undoing_an_open
    require "tmpdir"
    Dir.mktmpdir do |d|
      path = File.join(d, "f.txt")
      File.write(path, BLOCK)
      seed(BLOCK)
      vma.buf.set_filename(path)
      keys("enter")
      keys("enter")
      act "undo.last"
      assert_eq true, vma.buf.save
      assert_eq BLOCK, File.read(path)
    end
  end
end
