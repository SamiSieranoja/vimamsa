# Module help pages (lib/vimamsa/module_help.rb, modules/<name>/help.txt):
# there for every module, readable before the module is enabled, linked from
# Help ▸ Modules and from Settings ▸ Preferences ▸ Modules
class TestModuleHelp < VmaTest
  def with_module_state(name, enabled)
    old = cnf.modules.public_send(name).enabled?
    cnf.modules.public_send(name).enabled = enabled
    yield
  ensure
    cnf.modules.public_send(name).enabled = old
  end

  def test_every_module_has_a_page
    names = module_names
    assert names.include?("notebook"), names.inspect
    assert_eq names, module_help_names, "modules without modules/<name>/help.txt"
    names.each { |n|
      t = File.read(module_help_file(n))
      assert t.start_with?("❙"), "#{n}: title line"
      assert t.include?("◼ Set up"), "#{n}: a Set up section"
    }
  end

  # Before the module is enabled: its code isn't loaded, the page opens
  def test_page_before_enabling
    with_module_state("notebook", false) do
      b = show_help_page("module/notebook")
      assert_eq b, vma.buf
      assert b.read_only
      assert_eq "module/notebook", b.help_page
      assert b.to_s.start_with?("❙Calculation Notebook❙\nStatus: not enabled"), b.to_s[0, 120]
      assert b.to_s.include?("cnf.notebook.rocktave_dir")
      vma.buffers.close_current_buffer
    end
  end

  # Enabled since the page was opened: a new page with the new status
  def test_status_follows_the_setting
    with_module_state("calculator", false) do
      b = show_help_page("module/calculator")
      assert b.to_s.include?("Status: not enabled")
      assert_eq b, show_help_page("module/calculator"), "the same page while nothing changed"
      cnf.modules.calculator.enabled = true
      b2 = show_help_page("module/calculator")
      assert b2.to_s.include?("Status: enabled.")
      assert !vma.buffers.list.include?(b), "the old page is closed"
      vma.buffers.close_current_buffer
    end
  end

  def test_index_links_open_the_pages
    b = show_help_page("modules")
    assert b.read_only
    module_names.each { |n|
      i = b.to_s.index("⟦help:module/#{n}⟧")
      assert i, "#{n} not listed"
      assert b.to_s.include?(module_label(n)), "#{n}: label"
      b.set_pos(i + 2)
      b.handle_word(b.get_cur_nonwhitespace_word)
      assert_eq "module/#{n}", vma.buf.help_page
      vma.buffers.close_current_buffer
      vma.buffers.set_current_buffer_by_id(b.id)
    }
    # a module page links back to the index
    pg = show_help_page("module/tts")
    assert pg.to_s.include?("⟦help:modules⟧")
    vma.buffers.close_current_buffer
    vma.buffers.close_current_buffer
  end

  def test_unknown_module_page
    assert !module_help_page?("module/nosuchmodule")
    assert !module_help_page?("module/../help")
    assert module_help_page?("modules")
  end

  def test_help_menu_and_intro_link
    assert vma.actions.include?("help.modules")
    assert File.read(File.join(HELP_DIR, "intro.txt")).include?("⟦run:help.modules|")
  end

  def test_settings_rows_have_help
    mods = all_settings_defs.find { |s| s[:label] == "Modules" }[:settings]
    module_names.each { |n|
      row = mods.find { |s| s[:key] == [:modules, n.to_sym, :enabled] }
      assert_eq "module/#{n}", row[:help], n
    }
    # the button's window shows the page
    d = SettingsDialog.new
    w = d.show_help_window("module/notebook")
    t = w.child.child.buffer.text
    assert t.start_with?("Calculation Notebook\nStatus:"), t[0, 80]
    assert !t.include?("⦁")
    w.destroy
    d.instance_variable_get(:@window).destroy
  end

  # Every key a page names (⦁keys⦁) is bound once the module is enabled
  def test_keys_named_are_bound
    module_names.each do |n|
      keys = File.read(module_help_file(n)).scan(/⦁([^⦁\n]+)⦁/).flatten.uniq
      next if keys.empty?
      started = false
      if !vma.actions.dotted_ids.any? { |id| id.to_s.start_with?(n == "graphical_file_manager" ? "gfile." : "#{n}.") || (n == "terminal" && id.to_s.start_with?("term.")) }
        begin
          load ppath("modules/#{n}/#{n}.rb")
          vma.kbd.with_keywords(["module:#{n}"]) { send("#{n}_init") }
          started = true
        rescue LoadError => e
          puts "  (#{n}: not loaded here: #{e.message})"
          next
        end
      end
      bound = vma.kbd.bindings.map { |x| x[:keys].join(" ") }
      keys.each { |k| assert bound.include?(k), "#{n}: ⦁#{k}⦁ on its page isn't bound" }
    ensure
      send("#{n}_disable") if started
    end
  end
end
