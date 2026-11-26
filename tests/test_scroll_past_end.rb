# The buffer view has two rows of empty space below the last line
# (VSourceView#update_bottom_margin), so the end of the file can be scrolled
# up from the bottom edge of the view.

class TestScrollPastEnd < VmaTest
  def view
    vma.gui.buffers[buf.id]
  end

  def test_bottom_margin_is_two_rows
    row = view.font_row_height
    assert row > 0, "font_row_height should be positive, got #{row}"
    assert_eq VSourceView::SCROLL_PAST_END_ROWS * row, view.bottom_margin
  end

  def test_bottom_margin_follows_font_size
    original_size = get(cnf.font.size)
    before = view.bottom_margin
    cnf.font.size = original_size + 8
    gui_refresh_font
    drain_idle
    assert view.bottom_margin > before,
           "bottom_margin should grow with the font: #{before} -> #{view.bottom_margin}"
    assert_eq VSourceView::SCROLL_PAST_END_ROWS * view.font_row_height, view.bottom_margin
  ensure
    cnf.font.size = original_size if original_size
    gui_refresh_font rescue nil
  end

  def test_scrollable_area_extends_past_last_line
    buf.insert_txt((1..300).map { |i| "line #{i}" }.join("\n"))
    buf.set_pos(buf.size - 1)
    50.times { GLib::MainContext.default.iteration(false) }

    last = view.buffer.end_iter
    y, h = view.get_line_yrange(last)
    upper = view.vadjustment.upper
    assert upper >= y + h + view.bottom_margin,
           "scrollable height #{upper} should reach #{y + h} + margin #{view.bottom_margin}"
  end

  # A short file opened after a long, scrolled-down one must not keep a stale
  # y offset (blank view): see VSourceView#watch_vadjustment
  def test_short_buffer_after_scrolled_long_one_is_not_scrolled_off
    long = create_new_buffer((1..300).map { |i| "line #{i}" }.join("\n"), "long", true)
    long.set_pos(long.size - 1)
    50.times { GLib::MainContext.default.iteration(false) }
    short = create_new_buffer("a\nb\nc\n", "short", true)
    20.times { drain_idle; sleep 0.02 }
    v = vma.gui.buffers[short.id]
    assert_eq v.vadjustment.value.round, v.visible_rect.y
  ensure
    vma.buffers.close_buffer(short.id) if short
    vma.buffers.close_buffer(long.id) if long
  end
end
