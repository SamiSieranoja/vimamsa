require "tmpdir"

class TestCommandLine < VmaTest
  def cl
    vma.gui.cmd_line
  end

  def last_message
    vma.gui.instance_variable_get(:@minibuf_messages).first.to_s
  end

  def test_ruby_eval_echoes_result
    cl.execute("21 * 2")
    drain_idle
    assert last_message.include?("=> 42"), "eval result echoed, got: #{last_message.inspect}"
  end

  def test_ruby_can_edit_buffer
    cl.execute("buf.insert_txt('hello')")
    drain_idle
    assert_buf "hello\n"
  end

  def test_config_change_via_ruby
    prev = cnf.tab.width!
    cl.execute("cnf.tab.width = 8")
    assert_eq 8, cnf.tab.width!, "config changed via command line"
  ensure
    cnf.tab.width = prev
  end

  def test_ruby_error_is_caught
    cl.execute("nonexistent_method_xyz_123")
    drain_idle
    assert last_message.include?("ERROR:"), "error shown, got: #{last_message.inspect}"
  end

  def test_ruby_syntax_error_is_caught
    cl.execute("def broken(")
    drain_idle
    assert last_message.include?("ERROR:"), "syntax error shown, got: #{last_message.inspect}"
  end

  def test_bare_number_jumps_to_line
    vma.buf.set_content("one\ntwo\nthree\nfour\nfive\n")
    drain_idle
    cl.execute("3")
    drain_idle
    assert_eq 2, vma.buf.lpos, "jumped to line 3 (lpos 2)"
  end

  def test_shell_command_output_to_buffer
    cl.execute("!echo vmatest_shell_output")
    found = false
    50.times do
      drain_idle
      if vma.buf.to_s.include?("vmatest_shell_output")
        found = true
        break
      end
      sleep 0.1
    end
    assert found, "shell output opened in a new buffer"
  end

  def test_history_records_commands
    cl.execute("1 + 1")
    cl.execute("2 + 2")
    assert_eq "2 + 2", cl.history.last, "newest command last in history"
    assert cl.history.include?("1 + 1"), "older command kept in history"
  end

  def test_open_and_close
    act "mode.cmdline"
    stack = vma.gui.instance_variable_get(:@minibuf_stack)
    assert_eq "cmdline", stack.visible_child_name, "command line shown"
    cl.close
    drain_idle
    assert stack.visible_child_name != "cmdline", "command line hidden after close"
  end

  # ── Tab completes file names ──

  # A saved buffer in a temp dir holding foo_one, foo_two, bar/ and "my file.txt";
  # relative paths are relative to that buffer's directory.
  def with_completion_dir
    Dir.mktmpdir do |dir|
      %w[foo_one foo_two].each { |f| File.write(File.join(dir, f), "x\n") }
      File.write(File.join(dir, "my file.txt"), "x\n")
      File.write(File.join(dir, ".hidden"), "x\n")
      Dir.mkdir(File.join(dir, "bar"))
      File.write(File.join(dir, "bar", "inner.txt"), "x\n")
      File.write(File.join(dir, "here.txt"), "x\n")
      b = open_new_file(File.join(dir, "here.txt"))
      begin
        yield dir
      ensure
        cl.entry.text = ""
        vma.buffers.close_buffer(b.id)
      end
    end
  end

  def tab(typed, pos = -1)
    cl.entry.text = typed
    cl.entry.set_position(pos)
    cl.complete
    cl.entry.text
  end

  def test_tab_completes_single_dir_with_slash
    with_completion_dir { assert_eq "e bar/", tab("e ba") }
  end

  def test_tab_completes_common_prefix_and_lists
    with_completion_dir do
      assert_eq "e foo_", tab("e fo")
      assert last_message.include?("foo_one") && last_message.include?("foo_two"), last_message
    end
  end

  def test_tab_completes_inside_dir_and_absolute
    with_completion_dir do |dir|
      assert_eq "e bar/inner.txt", tab("e bar/in")
      assert_eq "!cat #{dir}/bar/inner.txt", tab("!cat #{dir}/bar/i")
    end
  end

  def test_tab_escapes_spaces_and_e_opens_it
    with_completion_dir do |dir|
      assert_eq "e my\\ file.txt", tab("e my")
      cl.execute(cl.entry.text)
      assert_eq File.join(dir, "my file.txt"), vma.buf.fname
      vma.buffers.close_buffer(vma.buf.id)
    end
  end

  def test_tab_completes_home
    home = File.expand_path("~")
    entry = Dir.children(home).reject { |n| n.start_with?(".") }.min
    skip "empty home dir" if entry.nil?
    others = Dir.children(home).select { |n| n.start_with?(entry) && n != entry }
    skip "#{entry} is a prefix of another name" unless others.empty?
    got = tab("e ~/#{entry}")
    want = "e ~/" + entry.gsub(/[^\w\/.~+,:@%=-]/) { |c| "\\" + c }
    want += "/" if File.directory?(File.join(home, entry))
    assert_eq want, got
  ensure
    cl.entry.text = ""
  end

  def test_tab_hidden_only_with_dot
    with_completion_dir do
      assert_eq "e .hidden", tab("e .hi")
      cl.entry.text = "e "
      cl.entry.set_position(-1)
      assert !cl.complete.include?(".hidden")
    end
  end

  def test_tab_in_middle_keeps_rest
    with_completion_dir { assert_eq "!ls bar/ -l", tab("!ls ba -l", 6) }
  end

  def test_tab_no_match_leaves_text
    with_completion_dir { assert_eq "e zzz", tab("e zzz") }
  end

  def test_tab_action_id_still_completes
    assert_eq "a.move.", tab("a.mov")
  ensure
    cl.entry.text = ""
  end

  # :! runs in the current file's directory, like completion resolves paths
  def test_shell_runs_in_buffer_dir
    with_completion_dir do |dir|
      cl.execute("!pwd")
      found = false
      50.times do
        drain_idle
        break if (found = vma.buf.to_s.include?(File.realpath(dir)))
        sleep 0.1
      end
      assert found, "pwd output: #{vma.buf.to_s.inspect}"
      vma.buffers.close_buffer(vma.buf.id)
    end
  end
end
