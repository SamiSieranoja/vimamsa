require "tmpdir"

class TestGraphicalFileManager < VmaTest
  def load_module
    load ppath("modules/graphical_file_manager/graphical_file_manager.rb")
  end

  def test_info_structure
    load ppath("modules/graphical_file_manager/graphical_file_manager_info.rb")
    info = graphical_file_manager_info
    assert_eq "Graphical File Manager", info[:name]
    assert_eq true, info[:no_restart]
  end

  def test_directory_model_returns_typed_sorted_entries
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      Dir.mkdir(File.join(dir, "zdir"))
      File.write(File.join(dir, "b.txt"), "bb")
      File.write(File.join(dir, "a.txt"), "a")
      File.write(File.join(dir, ".hidden"), "h")
      entries = Vimamsa::GraphicalFileManager::DirectoryModel.new.entries(dir)
      assert_eq %w[zdir a.txt b.txt], entries.map(&:name)
      assert_eq [:directory, :file, :file], entries.map(&:kind)
      assert entries.all? { |e| File.absolute_path(e.path) == e.path }, "paths should be absolute"
    end
  end

  def test_directory_model_hidden_toggle
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      File.write(File.join(dir, ".hidden"), "h")
      model = Vimamsa::GraphicalFileManager::DirectoryModel.new
      assert_eq [], model.entries(dir).map(&:name)
      assert_eq [".hidden"], model.entries(dir, show_hidden: true).map(&:name)
    end
  end

  def test_init_disable_cycle
    load_module
    graphical_file_manager_disable if vma.actions.include?("gfile.open")
    3.times do
      graphical_file_manager_init
      assert vma.actions.include?("gfile.open"), "action missing"
      assert vma.gui.menu.module_action?("gfile.open"), "menu missing"
      graphical_file_manager_disable
      assert !vma.actions.include?("gfile.open"), "action remains"
      assert !vma.gui.menu.module_action?("gfile.open"), "menu remains"
    end
  ensure
    graphical_file_manager_disable if vma.actions.include?("gfile.open")
  end

  def test_embeds_in_editor_area_and_restores_it
    load_module
    windows = vma.gui.instance_variable_get(:@windows)
    column = vma.gui.instance_variable_get(:@active_column)
    overlay = windows[column][:overlay]
    original = overlay.child
    editor_area = vma.gui.instance_variable_get(:@minibuf_vpane).start_child
    browser = Vimamsa::GraphicalFileManager::Browser.new(Dir.pwd).run
    assert browser, "browser did not open"
    assert vma.gui.editor_tool_active?("graphical_file_manager")
    assert original != overlay.child, "active buffer viewport was not replaced"
    assert editor_area.equal?(vma.gui.instance_variable_get(:@minibuf_vpane).start_child),
           "whole editor layout was replaced"

    browser.close
    assert_eq false, vma.gui.editor_tool_active?
    assert original.equal?(overlay.child), "buffer viewport was not restored"
  ensure
    Vimamsa::GraphicalFileManager.close if defined?(Vimamsa::GraphicalFileManager)
  end

  def test_editor_tool_routes_keys_to_browser
    load_module
    browser = nil
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir).run
      handle = vma.gui.editor_tool
      assert browser.respond_to?(:handle_key), "tool key target must be public"

      handle.handle_key_event(Gdk::Keyval::KEY_j, "j", :key_press)
      assert_eq 1, browser.send(:current_index)
      handle.handle_key_event(Gdk::Keyval::KEY_v, "v", :key_press)
      handle.handle_key_event(Gdk::Keyval::KEY_j, "j", :key_press)
      assert_eq %w[b c], browser.target_entries.map(&:name)
    ensure
      browser&.close
    end
  end

  def test_visual_mode_selects_range_and_escape_leaves_visual
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.send(:handle_key, "v")
      browser.send(:handle_key, "j")
      assert_eq %w[a b], browser.target_entries.map(&:name)
      selection = browser.instance_variable_get(:@tree).selection
      assert selection.path_is_selected?(Gtk::TreePath.new("0")), "visual anchor is not highlighted"
      assert selection.path_is_selected?(Gtk::TreePath.new("1")), "visual cursor is not highlighted"
      browser.send(:handle_key, "esc")
      assert_eq ["b"], browser.target_entries.map(&:name)
      assert_eq Gtk::SelectionMode::SINGLE, selection.mode
    end
  end

  def test_enter_opens_all_visually_selected_files
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      paths = %w[a.txt b.txt c.txt].map do |name|
        path = File.join(dir, name)
        File.write(path, name)
        path
      end
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      opened = []
      closed = false
      browser.define_singleton_method(:jump_to_file) { |path| opened << path }
      browser.define_singleton_method(:close) { closed = true }

      browser.handle_key("v")
      browser.handle_key("j")
      browser.handle_key("enter")

      assert_eq paths.first(2), opened
      assert_eq true, closed
    end
  end

  def test_easy_jump_selects_labeled_entry
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.send(:handle_key, "s")
      labels = browser.instance_variable_get(:@easy_jump_targets)
      label, index = labels.to_a.last
      label.each_char { |key| browser.send(:handle_key, key.downcase) }
      assert_eq index, browser.send(:current_index)
      assert_eq nil, browser.instance_variable_get(:@easy_jump_targets)
    end
  end

  def test_easy_jump_labels_are_rendered_in_file_rows
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      jump_column = browser.instance_variable_get(:@jump_column)
      store = browser.instance_variable_get(:@store)
      assert_eq true, jump_column.visible?
      rendered = []
      store.each { |_model, _path, iter| rendered << iter[Vimamsa::GraphicalFileManager::Browser::COL_EJ] }
      assert rendered.all? { |text| text.nil? || text.empty? }, "labels should be hidden before activation"
      browser.handle_key("s")
      labels = browser.instance_variable_get(:@easy_jump_labels)
      assert_eq true, jump_column.visible?
      rendered = []
      store.each { |_model, _path, iter| rendered << iter[Vimamsa::GraphicalFileManager::Browser::COL_EJ] }

      browser.entries.each do |entry|
        assert rendered.any? { |text| text.include?(">#{labels[entry.path]}<") },
               "missing easy-jump label for #{entry.name}: #{rendered.inspect}"
      end
      assert rendered.all? { |text| text.include?("foreground='#ff0000'") && text.include?("weight='bold'") },
             rendered.inspect

      label = browser.instance_variable_get(:@easy_jump_targets).keys.first
      label.each_char { |key| browser.handle_key(key.downcase) }
      assert_eq true, jump_column.visible?
      rendered = []
      store.each { |_model, _path, iter| rendered << iter[Vimamsa::GraphicalFileManager::Browser::COL_EJ] }
      assert rendered.all? { |text| text.nil? || text.empty? }, "labels should be hidden after completing a jump"

      browser.handle_key("s")
      assert_eq true, jump_column.visible?
      browser.handle_key("esc")
      assert_eq true, jump_column.visible?
      rendered = []
      store.each { |_model, _path, iter| rendered << iter[Vimamsa::GraphicalFileManager::Browser::COL_EJ] }
      assert rendered.all? { |text| text.nil? || text.empty? }, "labels should be hidden after cancelling a jump"
    end
  end

  def test_original_ordering_chords
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      old_path = File.join(dir, "a-old")
      new_path = File.join(dir, "z-new")
      File.write(old_path, "old")
      File.write(new_path, "new")
      now = Time.now
      File.utime(now - 60, now - 60, old_path)
      File.utime(now, now, new_path)
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)

      browser.handle_key("o")
      browser.handle_key("m")
      visible = browser.instance_variable_get(:@visible_entries)
      assert_eq %w[z-new a-old], visible.map(&:name)
      assert_eq :mtime, browser.instance_variable_get(:@sort)

      browser.handle_key("o")
      browser.handle_key("f")
      visible = browser.instance_variable_get(:@visible_entries)
      assert_eq %w[a-old z-new], visible.map(&:name)
      assert_eq :name, browser.instance_variable_get(:@sort)
    end
  end

  def test_size_and_git_ordering_chords
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      File.write(File.join(dir, "small"), "x")
      File.write(File.join(dir, "large"), "x" * 100)
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)

      browser.handle_key("o")
      browser.handle_key("s")
      visible = browser.instance_variable_get(:@visible_entries)
      assert_eq %w[large small], visible.map(&:name)
      assert_eq :size, browser.instance_variable_get(:@sort)

      entry = Vimamsa::GraphicalFileManager::Entry
      items = [
        entry.new(path: "/tracked", name: "tracked", kind: :file, size: 1,
                  mtime: Time.at(0), git_status: "tracked"),
        entry.new(path: "/unknown", name: "unknown", kind: :file, size: 1,
                  mtime: Time.at(0), git_status: nil),
        entry.new(path: "/untracked", name: "untracked", kind: :file, size: 1,
                  mtime: Time.at(0), git_status: "untracked"),
      ]
      browser.instance_variable_set(:@sort, :git)
      assert_eq %w[untracked tracked unknown], browser.send(:sort_entries, items).map(&:name)
    end
  end

  def test_view_uses_active_editor_scheme_colors
    load_module
    browser = Vimamsa::GraphicalFileManager::Browser.new(Dir.pwd)
    style = vma.buf.view.buffer.style_scheme.get_style("text")
    css = browser.instance_variable_get(:@theme_css_data)
    assert css.include?(style.background), css
    assert css.include?(style.foreground), css
  end

  def test_current_row_uses_active_scheme_selection_colors
    load_module
    browser = Vimamsa::GraphicalFileManager::Browser.new(Dir.pwd)
    selection = vma.buf.view.buffer.style_scheme.get_style("selection")
    css = browser.instance_variable_get(:@theme_css_data)
    assert css.include?(selection.background), css
    assert css.include?(selection.foreground), css
    assert css.include?("treeview.gfile-view:selected"), css
  end

  def test_search_mode_does_not_run_navigation_bindings
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)

      assert_eq true, browser.handle_key("/")
      assert_eq false, browser.handle_key("j")
      assert_eq 0, browser.send(:current_index)
      assert_eq true, browser.handle_key("esc")
      assert_eq true, browser.handle_key("j")
      assert_eq 1, browser.send(:current_index)
    end
  end

  def test_open_file_closes_tool_and_shows_opened_buffer
    load_module
    browser = nil
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      path = File.join(dir, "open-me.txt")
      File.write(path, "opened from graphical manager\n")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir).run

      assert_eq "open-me.txt", browser.current_entry.name
      assert_eq true, browser.handle_key("enter")
      assert_eq false, vma.gui.editor_tool_active?
      assert_eq path, vma.buf.fname

      windows = vma.gui.instance_variable_get(:@windows)
      column = vma.gui.instance_variable_get(:@active_column)
      assert windows[column][:overlay].child.equal?(windows[column][:sw]),
             "opened buffer viewport was not revealed"
      assert_eq "opened from graphical manager\n", vma.buf.to_s
    ensure
      browser&.close
    end
  end

  def test_default_location_selects_current_file
    load_module
    previous_buffer = vma.buf.id
    browser = nil
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      path = File.join(dir, "current.txt")
      File.write(path, "current\n")
      jump_to_file(path)

      browser = Vimamsa::GraphicalFileManager::Browser.new
      assert_eq dir, browser.directory
      assert_eq path, browser.current_entry.path
    ensure
      browser&.close
      vma.buffers.set_current_buffer(previous_buffer)
    end
  end
end
