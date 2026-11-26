# With a selection, the right-click menu offers selection actions besides
# Copy and Cut (CONTEXT_MENU_ITEMS_SELECTION, gui_sourceview.rb).
class TestContextMenuSelection < VmaTest
  def menu_labels
    m = buf.view.instance_variable_get(:@context_menu).menu_model
    (0...m.n_items).map { |i| m.get_item_attribute_value(i, "label", GLib::VariantType::STRING) }
  end

  # Select lines 1..2 of "c\nb\na\n" (from the start of line 1 to the end of line 2)
  # and open the context menu.
  def select_and_open_menu(text = "c\nb\na\n", sel_keys = "v j")
    buf.set_content(text)
    buf.set_pos(0)
    keys(sel_keys)
    drain_idle
    assert buf.selection_active?, "no selection"
    buf.view.show_context_menu(5, 5)
    drain_idle
  end

  def activate(action_id)
    vma.gui.app.lookup_action("ctx_#{action_id}").activate(nil)
    drain_idle
  ensure
    buf.view.instance_variable_get(:@context_menu)&.popdown
  end

  def test_selection_items_shown
    select_and_open_menu
    labels = menu_labels
    ["Copy", "Cut", "Delete selection", "Join lines", "Sort lines"].each do |l|
      assert labels.include?(l), "#{l} missing: #{labels.inspect}"
    end
    assert !labels.include?("To LaTeX itemize")
    assert !labels.include?("Filter: get numbers")
  ensure
    buf.view.instance_variable_get(:@context_menu)&.popdown
  end

  def test_no_selection_items_without_selection
    buf.set_content("abc\n")
    buf.view.show_context_menu(5, 5)
    drain_idle
    assert !menu_labels.include?("Sort lines"), menu_labels.inspect
  ensure
    buf.view.instance_variable_get(:@context_menu)&.popdown
  end

  def test_sort_lines
    select_and_open_menu("c\nb\na\n", "v j $")
    activate("sel.convert.sortlines")
    assert_eq "b\nc\na\n", buf.to_s
  end

  def test_join_lines
    select_and_open_menu("c\nb\na\n", "v j $")
    activate("sel.join")
    assert_eq "c b\na\n", buf.to_s
  end

  def test_delete_selection
    select_and_open_menu("c\nb\na\n", "v j")
    activate("sel.delete")
    assert_eq "\na\n", buf.to_s
  end
end
