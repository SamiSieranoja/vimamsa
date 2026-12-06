require "tmpdir"

class TestGraphicalFileManager < VmaTest
  def load_module
    load ppath("modules/graphical_file_manager/graphical_file_manager.rb")
    graphical_file_manager_init # the gfile key bindings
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
      browser.define_singleton_method(:put_aside) { closed = true }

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

      assert_eq true, browser.handle_key("f")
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
  def test_symlink_to_directory_can_be_entered
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      Dir.mkdir(File.join(dir, "real"))
      File.write(File.join(dir, "real", "inner"), "x")
      File.symlink(File.join(dir, "real"), File.join(dir, "link"))
      File.symlink(File.join(dir, "missing"), File.join(dir, "broken"))
      entries = Vimamsa::GraphicalFileManager::DirectoryModel.new.entries(dir)
      kinds = entries.to_h { |e| [e.name, e.kind] }
      assert_eq :directory, kinds["link"]
      assert_eq :symlink, kinds["broken"]
      assert_eq true, entries.find { |e| e.name == "link" }.symlink

      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.send(:select_index, browser.send(:instance_variable_get, :@visible_entries).index { |e| e.name == "link" })
      browser.handle_key("l")
      assert_eq File.join(dir, "link"), browser.directory
      assert_eq ["inner"], browser.entries.map(&:name)
    end
  end

  def test_parent_directory_selects_directory_left
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| Dir.mkdir(File.join(dir, name)) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(File.join(dir, "c"))
      browser.handle_key("h")
      assert_eq dir, browser.directory
      assert_eq "c", browser.current_entry.name
    end
  end

  def test_easy_jump_labels_only_visible_rows
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      (1..50).each { |i| File.write(File.join(dir, format("f%02d", i)), "x") }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      tree = browser.instance_variable_get(:@tree)
      def tree.visible_range
        [true, Gtk::TreePath.new("10"), Gtk::TreePath.new("19")]
      end
      browser.handle_key("s")
      targets = browser.instance_variable_get(:@easy_jump_targets)
      assert_eq (10..19).to_a, targets.values.sort
      assert_eq 1, targets.keys.map(&:size).uniq.first
      label, index = targets.to_a.last
      label.each_char { |key| browser.handle_key(key.downcase) }
      assert_eq index, browser.send(:current_index)
    end
  end

  def test_easy_jump_labels_stay_visible_at_end_of_long_list
    load_module
    browser = nil
    pump = lambda do
      deadline = Time.now + 0.5
      while Time.now < deadline
        GLib::MainContext.default.iteration(false) || sleep(0.01)
      end
    end
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      (1..234).each { |i| File.write(File.join(dir, format("f%03d", i)), "x") }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir).run
      tree = browser.instance_variable_get(:@tree)
      browser.send(:select_index, 233)
      pump.call
      ok, = tree.visible_range
      skip "file list not realized" unless ok
      browser.handle_key("s")
      pump.call
      targets = browser.instance_variable_get(:@easy_jump_targets)
      assert targets.values.include?(233), "last row has no label: #{targets.values.minmax.inspect}"
      _ok, first, last = tree.visible_range
      shown = first.to_s.to_i..last.to_s.to_i
      assert targets.values.all? { |i| shown.include?(i) },
             "labels #{targets.values.minmax.inspect} not in view #{shown}"
    ensure
      browser&.close
    end
  end

  def test_preview_shows_images
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      pb = GdkPixbuf::Pixbuf.new(colorspace: :rgb, has_alpha: false, bits_per_sample: 8, width: 7, height: 5)
      pb.fill!(0xff0000ff)
      pb.save(File.join(dir, "a.png"), "png")
      File.write(File.join(dir, "b.txt"), "hello\n")
      File.write(File.join(dir, "c.gif"), "not really a gif")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      picture = browser.instance_variable_get(:@preview_picture)
      text = browser.instance_variable_get(:@preview).buffer
      browser.handle_key("o")
      browser.handle_key("p")
      assert_eq true, picture.visible?
      assert_eq 7, picture.paintable.width
      assert text.text.include?("7 x 5 px"), text.text
      browser.handle_key("j")
      assert_eq false, picture.visible?
      assert text.text.include?("hello"), text.text
      browser.handle_key("j") # undecodable image falls back to the file preview
      assert_eq false, picture.visible?
      assert text.text.include?("not really a gif"), text.text
    end
  end

  def test_key_summary_is_two_rows_above_the_list
    load_module
    browser = Vimamsa::GraphicalFileManager::Browser.new(Dir.pwd)
    root = browser.instance_variable_get(:@root)
    children = []
    child = root.first_child
    while child
      children << child
      child = child.next_sibling
    end
    grid = children.find { |c| c.is_a?(Gtk::Grid) }
    assert grid, "no key summary grid"
    assert_eq 1, children.index(grid), "key summary should be right below the header"
    assert_eq 2, Vimamsa::GraphicalFileManager::Browser::KEY_SUMMARY.size
    assert grid.get_child_at(0, 1), "second row missing"
  end

  def test_easy_jump_labels_are_unique_for_many_entries
    load_module
    browser = Vimamsa::GraphicalFileManager::Browser.new(Dir.pwd)
    [1, 26, 27, 676, 677, 2000].each do |count|
      labels = browser.send(:easy_jump_labels, count)
      assert_eq count, labels.size
      assert_eq count, labels.uniq.size
      assert_eq 1, labels.map(&:size).uniq.size
    end
  end

  def test_paste_refuses_directory_into_itself_and_cut_into_same_dir_is_noop
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      sub = File.join(dir, "sub")
      Dir.mkdir(sub)
      File.write(File.join(dir, "f.txt"), "f")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)

      browser.instance_variable_set(:@copied_paths, [sub])
      browser.send(:load_directory, sub)
      browser.send(:paste_here)
      assert_eq [], Dir.children(sub)

      browser.send(:load_directory, dir)
      browser.instance_variable_set(:@copied_paths, [])
      browser.instance_variable_set(:@cut_paths, [File.join(dir, "f.txt")])
      browser.send(:paste_here)
      assert_eq %w[f.txt sub], Dir.children(dir).sort
      assert_eq [], browser.instance_variable_get(:@cut_paths)

      browser.instance_variable_set(:@cut_paths, [File.join(dir, "f.txt")])
      browser.send(:load_directory, sub)
      browser.send(:paste_here)
      assert_eq ["f.txt"], Dir.children(sub)
      assert_eq "f.txt", browser.current_entry.name
    end
  end

  def test_keys_go_through_gfile_mode_and_close_restores_mode
    load_module
    browser = nil
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      assert_mode :command
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir).run
      assert_mode :gfile
      keys("G")
      assert_eq "c", browser.current_entry.name
      keys("g g")
      assert_eq "a", browser.current_entry.name
      bindkey "gfile x", "gfile.down" # rebindable like any key
      keys("x")
      assert_eq "b", browser.current_entry.name
      keys("esc")
      assert_eq false, vma.gui.editor_tool_active?
      assert_mode :command
    ensure
      unbindkey "gfile x"
      browser&.close
    end
  end

  def test_yy_copies_path_and_p_pastes_file_in_other_directory
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      sub = File.join(dir, "sub")
      Dir.mkdir(sub)
      File.write(File.join(dir, "f.txt"), "f")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.handle_key("j") # sub/ is first
      assert_eq "f.txt", browser.current_entry.name
      browser.handle_key("y")
      browser.handle_key("y")
      assert_eq File.join(dir, "f.txt"), vma.clipboard.get
      browser.send(:load_directory, sub)
      browser.handle_key("p")
      assert_eq ["f.txt"], Dir.children(sub)
      assert_eq "f", File.read(File.join(sub, "f.txt"))
      assert_eq true, File.exist?(File.join(dir, "f.txt")), "copy must keep the source"
      # Pasting again does not overwrite: a numbered copy
      browser.handle_key("p")
      assert_eq %w[f.txt f_copy1.txt], Dir.children(sub).sort
      assert_eq "f_copy1.txt", browser.current_entry.name

      # The copied file survives closing the manager
      other = Vimamsa::GraphicalFileManager::Browser.new(dir)
      other.send(:load_directory, File.join(dir))
      other.handle_key("p")
      assert_eq %w[f.txt f_copy1.txt sub], Dir.children(dir).sort
    end
  ensure
    Vimamsa::GraphicalFileManager.file_clipboard = [[], []]
  end

  def test_single_y_copies_visual_range_and_marks
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.handle_key("v")
      browser.handle_key("j")
      browser.handle_key("y")
      assert_eq [File.join(dir, "a"), File.join(dir, "b")].join("\n"), vma.clipboard.get
      assert_eq 1, browser.send(:target_entries).size, "visual mode should end"
      # The next y starts yy again (no selection left).
      browser.handle_key("y")
      assert_eq [File.join(dir, "a"), File.join(dir, "b")].join("\n"), vma.clipboard.get
      browser.handle_key("y")
      assert_eq File.join(dir, "b"), vma.clipboard.get

      browser.handle_key("m")
      browser.handle_key("y")
      assert_eq File.join(dir, "b"), vma.clipboard.get
      assert_eq 0, browser.marked.size, "marks should be cleared after copying"
    end
  ensure
    Vimamsa::GraphicalFileManager.file_clipboard = [[], []]
  end

  def test_rename_keeps_cursor_on_renamed_entry
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.handle_key("j")
      entry = browser.current_entry
      browser.send(:rename_entry, entry, "zz")
      assert_eq %w[a c zz], browser.entries.map(&:name)
      assert_eq "zz", browser.current_entry.name
      browser.send(:rename_entry, browser.current_entry, "..")
      assert_eq %w[a c zz], Dir.children(dir).sort
    end
  end

  # Rename and delete take the file's edit history along (buffer_history.rb)
  def test_rename_and_delete_take_the_history
    load_module
    saved = [cnf.history.enabled!, cnf.history.location!]
    cnf.history.enabled = true
    cnf.history.location = "beside"
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      dir = File.realpath(dir)
      path = File.join(dir, "n.txt")
      File.write(path, "abc\n")
      b = Buffer.new(read_file_with_format(path)[0], path)
      b.add_change(ChangeSet.insert(0, "x"))
      b.save
      hist = ->(name) { File.join(dir, ".vimamsa", "#{name}.hist") }
      assert File.exist?(hist.("n.txt"))
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.send(:rename_entry, browser.entries.find { |e| e.name == "n.txt" }, "m.txt")
      assert !File.exist?(hist.("n.txt"))
      assert File.exist?(hist.("m.txt")), "moved with the file"
      browser.send(:delete_entries, [browser.entries.find { |e| e.name == "m.txt" }])
      assert !File.exist?(hist.("m.txt")), "deleted with the file"
    end
  ensure
    cnf.history.enabled, cnf.history.location = saved if saved
  end

  def test_hidden_toggle_key_keeps_cursor
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b .h].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.handle_key("j")
      browser.handle_key(".")
      assert_eq %w[.h a b], browser.entries.map(&:name)
      assert_eq "b", browser.current_entry.name
    end
  end
  def test_rename_dialog_prefills_current_name
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      File.write(File.join(dir, "a<b>.txt"), "a")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      dialog = nil
      original = Vimamsa::OneInputAction.instance_method(:run)
      Vimamsa::OneInputAction.define_method(:run) { dialog = self; original.bind(self).call }
      browser.handle_key("r")
      assert dialog, "rename dialog did not open"
      assert_eq "a<b>.txt", dialog.instance_variable_get(:@entry1).text
      dialog.instance_variable_get(:@window).destroy
    ensure
      Vimamsa::OneInputAction.define_method(:run, original) if original
    end
  end

  def test_actions_dialog_runs_action_by_key
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      File.write(File.join(dir, "a"), "a")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      confirmed = nil
      original = Vimamsa::Gui.method(:confirm)
      Vimamsa::Gui.define_singleton_method(:confirm) { |title, *_rest, **_kw| confirmed = title }
      browser.handle_key("a")
      assert browser.instance_variable_get(:@actions_key).call("d"), "d was not handled"
      assert_eq "Delete 1 selected item(s)?", confirmed
      browser.handle_key("a")
      assert !browser.instance_variable_get(:@actions_key).call("w"), "unbound key was handled"
      assert browser.instance_variable_get(:@actions_key).call("q"), "q did not cancel"
    ensure
      Vimamsa::Gui.define_singleton_method(:confirm, original) if original
    end
  end

  def test_actions_header_names_target_and_clipboard
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.send(:set_file_clipboard)
      header = proc { browser.send(:actions_header_lines, browser.target_entries) }
      assert_eq ["Target: a"], header.call
      browser.handle_key("m")
      browser.handle_key("m")
      assert_eq ["Target: 2 marked"], header.call
      browser.send(:set_file_clipboard, copied: [File.join(dir, "c")])
      assert_eq ["Target: 2 marked", "Clipboard: c (copied)"], header.call
      browser.send(:set_file_clipboard, cut: [File.join(dir, "a"), File.join(dir, "b")])
      assert_eq "Clipboard: 2 files (cut)", header.call.last
    end
  ensure
    Vimamsa::GraphicalFileManager.file_clipboard = [[], []]
  end

  def test_preview_of_empty_file
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      File.write(File.join(dir, "empty"), "")
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      text = browser.send(:preview_text, browser.current_entry)
      assert text.start_with?(File.join(dir, "empty")), "unexpected preview: #{text}"
    end
  end

  def test_slash_searches_names_and_n_repeats
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[apple banana cherry grape Pineapple].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      dialog = nil
      original = Vimamsa::OneInputAction.instance_method(:run)
      Vimamsa::OneInputAction.define_method(:run) { dialog = self; original.bind(self).call }
      browser.handle_key("/")
      assert dialog, "search prompt did not open"
      dialog.instance_variable_get(:@window).destroy
      # Starts after the cursor (apple), case-insensitive for lowercase text.
      browser.send(:search_entries, "apple")
      assert_eq "Pineapple", browser.current_entry.name
      browser.handle_key("n")
      assert_eq "apple", browser.current_entry.name, "n should wrap around"
      browser.handle_key("N")
      assert_eq "Pineapple", browser.current_entry.name
      # Uppercase makes it case-sensitive.
      browser.send(:search_entries, "P")
      assert_eq "Pineapple", browser.current_entry.name
      browser.handle_key("n")
      assert_eq "Pineapple", browser.current_entry.name
      assert_eq 5, browser.entries.size, "search must not filter the list"
    ensure
      Vimamsa::OneInputAction.define_method(:run, original) if original
    end
  end

  def test_mark_updates_rows_in_place
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      store = browser.instance_variable_get(:@store)
      deleted = 0
      store.signal_connect("row-deleted") { deleted += 1 }
      browser.handle_key("m")
      assert_eq 0, deleted, "marking must not rebuild the list (it resets the scroll)"
      assert_eq "✓ a", store.get_value(store.iter_first, 0)
      assert_eq "b", browser.current_entry.name
      browser.handle_key("v")
      browser.handle_key("j")
      assert_eq 0, deleted
    end
  end

  def test_tab_switches_between_buffer_and_file_manager
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      File.write(File.join(dir, "d.txt"), "text\n")
      Vimamsa::GraphicalFileManager.close
      act("gfile.open")
      browser = Vimamsa::GraphicalFileManager.browser
      assert browser, "file manager did not open (tool active: #{vma.gui.editor_tool&.id.inspect})"
      browser.load_directory(dir)
      browser.handle_key("j")
      browser.handle_key("m")
      buffer = vma.buf

      browser.handle_key("tab")
      assert_eq false, vma.gui.editor_tool_active?
      assert vma.buf.equal?(buffer), "tab should show the buffer under the file manager"
      act("buf.switch.last")
      assert vma.gui.editor_tool_active?("graphical_file_manager"), "tab did not return"
      assert Vimamsa::GraphicalFileManager.browser.equal?(browser), "state was not kept"
      assert_eq "c", browser.current_entry.name
      assert browser.marked.include?(File.join(dir, "b")), "marks were lost"

      # Opening a file makes the file manager the previous "buffer".
      browser.handle_key("G")
      browser.handle_key("enter")
      assert_eq File.join(dir, "d.txt"), vma.buf.fname
      act("buf.switch.last")
      assert vma.gui.editor_tool_active?("graphical_file_manager")
      browser.handle_key("tab")
      assert_eq File.join(dir, "d.txt"), vma.buf.fname

      # A buffer switch elsewhere forgets it: tab is then the usual switch.
      bufs.set_current_buffer(buffer.id)
      act("buf.switch.last")
      assert_eq false, vma.gui.editor_tool_active?
      assert_eq File.join(dir, "d.txt"), vma.buf.fname
    ensure
      Vimamsa::GraphicalFileManager.close
    end
  end

  def test_enter_on_directory_path_opens_file_manager
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      sub = File.join(dir, "sub")
      Dir.mkdir(sub)
      File.write(File.join(sub, "x"), "x")
      vma.buf.set_content("see #{sub} here\n")
      vma.buf.set_pos(6)
      act("jump.line")
      assert vma.gui.editor_tool_active?("graphical_file_manager"), "file manager did not open"
      assert_eq sub, Vimamsa::GraphicalFileManager.browser.directory
      assert_eq "x", Vimamsa::GraphicalFileManager.browser.current_entry.name
    ensure
      Vimamsa::GraphicalFileManager.close
    end
  end
end
