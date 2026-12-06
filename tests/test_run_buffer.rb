require "tmpdir"

# Run buffers: commands in a terminal (VTE) inside the editor (terminal module,
# modules/terminal/run_buffer.rb; doc/terminal_buttons_plan.md part 1)
class TestRunBuffer < VmaTest
  def load_module
    begin
      require "vte4"
    rescue LoadError
      skip "VTE (vte4 gem) not available"
    end
    load ppath("modules/terminal/terminal.rb")
    terminal_init unless vma.actions.include?("term.run.kill")
  end

  def wait_until(secs = 10)
    t = Time.now
    until yield || Time.now - t > secs
      GLib::MainContext.default.iteration(false) || sleep(0.01)
    end
    yield
  end

  def run_and_wait(cmd, **opt)
    job = term_run(cmd, **opt)
    assert wait_until { !job.running? }, "#{cmd} did not finish"
    drain_idle
    job
  end

  def test_output_and_exit_status_go_to_buffer_and_history
    load_module
    Dir.mktmpdir("vma-run-") do |dir|
      job = run_and_wait("echo hi from $PWD; exit 3", cwd: dir)
      b = job.buf
      assert b.to_s.include?("hi from #{File.realpath(dir)}"), b.to_s
      assert b.to_s.include?("[exit 3 · "), b.to_s
      assert_eq "✗", b.panel_icon
      assert_eq false, b.read_only
      assert job.view.nil?, "the run view is removed"
      hist = File.read(job.history_file)
      assert hist.include?("# command: echo hi from $PWD; exit 3"), hist
      assert hist.include?("# exit: 3"), hist
      assert hist.include?("hi from"), hist
      assert_mode :command
    end
  end

  def test_run_mode_view_and_interactive_mode
    load_module
    Dir.mktmpdir("vma-run-") do |dir|
      job = term_run("read x; echo got $x", cwd: dir)
      drain_idle
      assert job.running?
      assert_mode :run
      assert job.view.host, "the run view is over the text view"
      assert job.view.summary_text.include?("ctrl! interactive"), job.view.summary_text
      assert_eq true, job.buf.read_only
      keys("x") # non-interactive: an editor key, not the program's
      assert job.running?
      act("term.run.interactive")
      assert_eq true, job.interactive?
      assert_eq true, vma.gui.kbd_passthrough?
      assert job.view.summary_text.include?("INTERACTIVE"), job.view.summary_text
      # ctrl pressed and released alone: back to run mode
      ctrl = Gdk::Keyval::KEY_Control_L
      vma.gui.passthrough_watch.call(ctrl, :key_press)
      vma.gui.passthrough_watch.call(ctrl, :key_release)
      drain_idle
      assert_eq false, job.interactive?
      assert_eq false, vma.gui.kbd_passthrough?
      job.term.feed_child("abc\r")
      assert wait_until { !job.running? }
      drain_idle
      assert job.buf.to_s.include?("got abc"), job.buf.to_s
      assert_eq "✓", job.buf.panel_icon
    end
  end

  def press_release(name)
    kv = Gdk::Keyval.from_name(name)
    v = vma.buf.view
    v.handle_key_event(kv, "", :key_press)
    v.handle_key_event(kv, "", :key_release)
    drain_idle
  end

  def test_ctrl_tap_gives_the_terminal_the_focus
    load_module
    job = term_run("sleep 30", cwd: Dir.tmpdir)
    drain_idle
    press_release("Control_L") # through the view, as a real key (draws the cursor after)
    assert_eq true, job.interactive?
    # (focus_widget: has_focus? needs an active window, which a headless one isn't)
    assert vma.gui.window.focus_widget.equal?(job.term), "focus in the terminal, not #{vma.gui.window.focus_widget.class}"
    vma.buf.view.draw_cursor
    assert vma.gui.window.focus_widget.equal?(job.term), "drawing the cursor leaves the focus alone"
    ctrl = Gdk::Keyval::KEY_Control_L
    vma.gui.passthrough_watch.call(ctrl, :key_press)
    vma.gui.passthrough_watch.call(ctrl, :key_release)
    drain_idle
    assert_eq false, job.interactive?
    assert vma.gui.window.focus_widget.equal?(vma.buf.view), "back to the editor"
    job.kill
    assert wait_until { !job.running? }
  end

  # Caps Lock remapped to Control sends Caps_Lock, with Control in the state
  # on release: its tap leaves interactive mode. A plain Caps Lock doesn't.
  def test_caps_lock_as_ctrl_leaves_interactive_mode
    load_module
    job = term_run("sleep 30", cwd: Dir.tmpdir)
    drain_idle
    act("term.run.interactive")
    assert_eq true, job.interactive?
    caps = Gdk::Keyval::KEY_Caps_Lock
    vma.gui.passthrough_watch.call(caps, :key_press)
    vma.gui.passthrough_watch.call(caps, :key_release, Gdk::ModifierType.new(0))
    drain_idle
    assert_eq true, job.interactive?, "plain caps lock must not leave"
    vma.gui.passthrough_watch.call(caps, :key_press)
    vma.gui.passthrough_watch.call(caps, :key_release, Gdk::ModifierType::CONTROL_MASK)
    drain_idle
    assert_eq false, job.interactive?
    job.kill
    assert wait_until { !job.running? }
  end

  def test_copy_and_paste
    load_module
    job = term_run("echo copy-me-123; read x; echo got $x", cwd: Dir.tmpdir)
    assert wait_until { job.terminal_text.include?("copy-me-123") }
    job.term.select_all
    keys("y")
    assert vma.registers['"'].text.include?("copy-me-123"), vma.registers['"'].text.inspect
    # ctrl-shift-c in interactive mode copies too, and doesn't reach the program
    vma.registers.store("other", linewise: false, kind: :yank)
    act("term.run.interactive")
    m = vma.kbd.modifiers
    m[:ctrl] = m[:shift] = true
    assert_eq true, vma.gui.passthrough_watch.call(Gdk::Keyval::KEY_C, :key_press)
    m[:ctrl] = m[:shift] = false
    assert vma.registers['"'].text.include?("copy-me-123")
    job.leave_interactive
    # p pastes the clipboard into the program
    set_system_clipboard("pasted-456\n")
    drain_idle
    keys("p")
    assert wait_until { !job.running? }, job.terminal_text.to_s
    drain_idle
    assert job.buf.to_s.include?("got pasted-456"), job.buf.to_s
  end

  def test_kill_and_back_keep_running
    load_module
    job = term_run("sleep 100", cwd: Dir.tmpdir)
    drain_idle
    other = vma.buffers.list.find { |b| !b.equal?(job.buf) }
    keys("b")
    drain_idle
    assert !vma.buf.equal?(job.buf), "b goes back to the previous buffer"
    assert job.running?
    assert job.view.host.nil?, "the run view leaves the column with its buffer"
    vma.buffers.set_current_buffer(job.buf.id)
    drain_idle
    assert job.view.host, "switching back shows the run view again"
    keys("K")
    assert wait_until { !job.running? }
    drain_idle
    assert job.buf.to_s.include?("[killed"), job.buf.to_s
  end

  def test_running_again_closes_the_finished_buffer
    load_module
    Dir.mktmpdir("vma-run-") do |dir|
      f = File.join(dir, "notes.txt")
      File.write(f, "x\n")
      j1 = run_and_wait("echo one", launched_from: f)
      j2 = run_and_wait("echo one", launched_from: f)
      assert !vma.buffers.list.any? { |b| b.equal?(j1.buf) }, "the old run buffer is closed"
      assert vma.buffers.list.any? { |b| b.equal?(j2.buf) }
      assert File.exist?(j1.history_file) && File.exist?(j2.history_file)
      assert j1.history_file != j2.history_file
    end
  end

  def test_output_only_streams_text_without_terminal
    load_module
    job = term_run("echo one; sleep 0.5; echo two", cwd: Dir.tmpdir, output_only: true)
    assert job.term.nil?
    assert wait_until { job.buf.to_s.include?("one") }, job.buf.to_s
    assert job.running?
    assert !job.buf.to_s.include?("two")
    assert wait_until { !job.running? }
    drain_idle
    assert job.buf.to_s.include?("one\ntwo\n[exit 0 · "), job.buf.to_s
    assert_mode :command
  end

  def test_file_view_shows_run_buffers_under_their_file
    load_module
    shown = vma.gui.file_panel_shown?
    act "panel.files.toggle" unless shown
    Dir.mktmpdir("vma-run-") do |dir|
      f = File.join(dir, "tasks.txt")
      File.write(f, "x\n")
      jump_to_file(f)
      fbuf = vma.buf
      job = term_run("sleep 100", launched_from: f)
      drain_idle
      panel = vma.gui.file_panel
      entry = panel.grouped_buffers.flat_map { |_, fs| fs }.find { |e| e[:buf].equal?(fbuf) }
      assert entry, "file entry"
      assert_eq [job.buf.id], entry[:children].map { |k| k[:buf].id }
      assert panel.row_labels[job.buf.id].include?("▶ $ sleep 100"), panel.row_labels[job.buf.id]
      order = panel.panel_entries.map { |e| e[:buf]&.id }
      assert_eq order.index(fbuf.id) + 1, order.index(job.buf.id)

      # The file is closed: a gray entry holds its run buffers
      vma.buffers.close_buffer(fbuf.id, auto_open: false)
      drain_idle
      gray = panel.panel_entries.find { |e| e[:buf].nil? }
      assert gray, "gray entry for the closed file"
      assert_eq f, gray[:path]
      assert_eq [job.buf.id], gray[:children].map { |k| k[:buf].id }
      panel.activate_row_id(panel.entry_id(gray))
      drain_idle
      assert_eq f, vma.buf.fname, "the gray row opens the file"

      job.kill
      assert wait_until { !job.running? }
      drain_idle
      assert panel.row_labels[job.buf.id].include?("✗"), panel.row_labels[job.buf.id]
      vma.buffers.close_buffer(vma.buf.id)
      drain_idle
      assert panel.panel_entries.any? { |e| e[:buf].nil? && e[:path] == f },
             "gray entry stays while a finished run buffer is open"
      vma.buffers.close_buffer(job.buf.id, auto_open: false)
      drain_idle
      assert !panel.panel_entries.any? { |e| e[:buf].nil? && e[:path] == f },
             "gray entry goes with the last run buffer"
    end
  ensure
    act "panel.files.toggle" if vma.gui.file_panel_shown? && !shown
  end

  def test_closing_a_running_buffer_asks_first
    load_module
    PopupFormGenerator.reset_popup_queue
    job = term_run("sleep 100", cwd: Dir.tmpdir)
    drain_idle
    vma.buffers.close_buffer(job.buf.id)
    assert vma.buffers.list.any? { |b| b.equal?(job.buf) }, "still open"
    assert PopupFormGenerator.popup_active?, "asks"
    job.kill
    assert wait_until { !job.running? }
  ensure
    PopupFormGenerator.reset_popup_queue
  end

  def button_file(dir, text)
    f = File.join(dir, "panel.txt")
    File.write(f, text)
    jump_to_file(f)
    b = vma.buf
    b.hpt_hidden = true
    drain_idle
    [f, b]
  end

  def test_button_asks_once_then_runs_when_trusted
    load_module
    PopupFormGenerator.reset_popup_queue
    Dir.mktmpdir("vma-run-") do |dir|
      Dir.mkdir(File.join(dir, "sub"))
      f, b = button_file(dir, "⟦sh:Where|pwd|./sub⟧ ⟦sh!:Out|echo out-only⟧\n")
      _a, btn = b.hpt_buttons[0]
      assert !btn.css_classes.include?("hpt-button-disabled"), "the module is on"
      b.set_pos(0)
      keys("enter")
      assert PopupFormGenerator.popup_active?, "asks the first time"
      assert $term_trust_last_params["title"].include?("$ pwd"), $term_trust_last_params["title"]
      PopupFormGenerator.reset_popup_queue
      $term_trust_last_params[:callback].call({ "always" => "submit" })
      job = Vimamsa::RunJob.find([f, "pwd", File.join(dir, "sub"), false])
      assert job, "ran with the button's cwd"
      assert wait_until { !job.running? }
      drain_idle
      assert job.buf.to_s.include?(File.realpath(File.join(dir, "sub"))), job.buf.to_s
      # trusted now: the same button runs without asking
      vma.buffers.set_current_buffer(b.id)
      drain_idle
      b.set_pos(0)
      keys("enter")
      assert !PopupFormGenerator.popup_active?, "doesn't ask again"
      # the file's other command wasn't shown, so it still asks
      vma.buffers.set_current_buffer(b.id)
      drain_idle
      b.set_pos(b.to_s.index("⟦sh!"))
      keys("enter")
      assert PopupFormGenerator.popup_active?, "another command in the file asks"
      assert $term_trust_last_params["title"].include?("$ echo out-only"), $term_trust_last_params["title"]
      PopupFormGenerator.reset_popup_queue
      $term_trust_last_params[:callback].call({ "once" => "submit" })
      out = Vimamsa::RunJob.find([f, "echo out-only", dir, true])
      assert out && out.output_only
      assert wait_until { !out.running? }
      assert_eq false, term_trusted?(b, "sh!", hpt_parse_sh("Out|echo out-only")), "Run once doesn't trust"
      # a changed command (or cwd) asks again
      assert_eq true, term_trusted?(b, "sh", hpt_parse_sh("Where|pwd|./sub"))
      assert_eq false, term_trusted?(b, "sh", hpt_parse_sh("Where|pwd|./other"))
      assert_eq false, term_trusted?(b, "sh", hpt_parse_sh("Where|pwd; rm x|./sub"))
    end
  ensure
    PopupFormGenerator.reset_popup_queue
  end

  def test_trusted_dirs_never_ask
    load_module
    PopupFormGenerator.reset_popup_queue
    old = cnf.hpt.trusted_dirs!
    Dir.mktmpdir("vma-run-") do |dir|
      cnf.hpt.trusted_dirs = [dir]
      f, b = button_file(dir, "⟦sh:Hi|echo hi⟧\n")
      b.set_pos(0)
      keys("enter")
      assert !PopupFormGenerator.popup_active?
      job = Vimamsa::RunJob.find([f, "echo hi", dir, false])
      assert job
      assert wait_until { !job.running? }
    end
  ensure
    cnf.hpt.trusted_dirs = old
    PopupFormGenerator.reset_popup_queue
  end

  def test_two_columns_open_in_the_other_column
    load_module
    g = vma.gui
    was = g.two_column
    g.set_two_column unless was
    drain_idle
    col = g.active_window[:id]
    job = run_and_wait("echo x", cwd: Dir.tmpdir)
    assert g.active_window[:id] != col, "the other column"
    assert g.active_window[:sw].child.bufo.equal?(job.buf)
  ensure
    g.toggle_two_column if !was && g.two_column
  end

  def test_history_tail_keeps_the_end_within_the_limit
    load_module
    out = (1..2000).map { |i| "line #{i} äö" }.join("\n")
    assert_eq out, Vimamsa::RunJob.history_tail(out, 0)
    assert_eq out, Vimamsa::RunJob.history_tail(out, 1_000_000, 200)
    cut = Vimamsa::RunJob.history_tail(out, 5000, 200)
    assert cut.bytesize <= 4800, "#{cut.bytesize} bytes"
    assert cut.start_with?("[... "), cut[0, 80]
    assert cut.end_with?("line 2000 äö")
    assert cut.lines[1].start_with?("line "), "starts at a whole line: #{cut.lines[1]}"
    assert cut.valid_encoding?
  end

  def test_history_file_is_limited
    load_module
    old = cnf.terminal.run_history_max_bytes!
    cnf.terminal.run_history_max_bytes = 3000
    Dir.mktmpdir("vma-run-") do |dir|
      job = run_and_wait("seq 1 5000", cwd: dir)
      assert File.size(job.history_file) <= 3000, "#{File.size(job.history_file)} bytes"
      hist = File.read(job.history_file)
      assert hist.include?("# command: seq 1 5000"), hist[0, 200]
      assert hist.rstrip.end_with?("5000"), hist[-100..]
    end
  ensure
    cnf.terminal.run_history_max_bytes = old
  end
end
