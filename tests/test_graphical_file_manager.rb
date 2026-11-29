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

  def test_visual_mode_selects_range_and_escape_leaves_visual
    load_module
    Dir.mktmpdir("vimamsa-gfile-") do |dir|
      %w[a b c].each { |name| File.write(File.join(dir, name), name) }
      browser = Vimamsa::GraphicalFileManager::Browser.new(dir)
      browser.send(:handle_key, "v")
      browser.send(:handle_key, "j")
      assert_eq %w[a b], browser.target_entries.map(&:name)
      browser.send(:handle_key, "esc")
      assert_eq ["b"], browser.target_entries.map(&:name)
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
end
