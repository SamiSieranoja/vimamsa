require "tmpdir"

# Hidden-markup mode (lib/vimamsa/hpt_markup.rb; doc/terminal_buttons_plan.md
# part 2 and 3): marks hidden with a GTK tag, the text unchanged
class TestHptHiddenMarkup < VmaTest
  def setup_text(text)
    b = vma.buf
    b.set_content(text)
    b.set_language("hyperplaintext")
    b.hpt_hidden = true
    vma.buf.view.handle_deltas
    drain_idle
    b
  end

  def hidden_tag_at?(b, pos)
    vbuf = b.view.buffer
    tag = vbuf.tag_table.lookup("hpt_hidden")
    tag && vbuf.get_iter_at(offset: pos).has_tag?(tag)
  end

  def type(text)
    text.each_char { |c| keys(c == " " ? "space" : c) }
  end

  def test_tags_are_on_exactly_the_marks
    b = setup_text("a ⦁b⦁ ╱c╱\n❙T❙\n◼ H\n⟦file⟧ ⟦img:x.png⟧\n")
    hidden = []
    b.to_s.each_char.with_index { |ch, i| hidden << i if hidden_tag_at?(b, i) }
    marks = []
    s = b.to_s
    [s.index("⦁"), s.rindex("⦁"), s.index("╱"), s.rindex("╱"), s.index("❙"), s.rindex("❙"),
     s.index("◼"), s.index("◼") + 1, s.index("⟦file"), s.index("⟧")].each { |i| marks << i }
    assert_eq marks.sort, hidden
    b.hpt_hidden = false
    drain_idle
    assert !b.to_s.each_char.with_index.any? { |_c, i| hidden_tag_at?(b, i) }, "all tags removed"
  end

  def test_cursor_never_stops_on_a_mark
    b = setup_text("a ⦁bc⦁ ╱d╱ e\n")
    b.set_pos(0)
    seen = []
    12.times { keys("l"); seen << b.pos }
    assert seen.none? { |p| b.hpt_hidden_at?(p) }, seen.inspect
    12.times { keys("h"); seen << b.pos }
    assert seen.none? { |p| b.hpt_hidden_at?(p) }, seen.inspect
  end

  # A mark at the very start of the buffer: the cursor steps off it, and x
  # there deletes the first visible char, never the mark
  def test_mark_at_the_start_of_the_buffer
    b = setup_text("◼ Title\ntext\n")
    b.set_pos(3)
    keys("g g")
    assert !b.hpt_hidden_at?(b.pos), "cursor at #{b.pos}"
    b.set_pos(0)
    keys("x")
    assert_buf "◼ itle\ntext\n"
    b = setup_text("❙Doc❙\ntext\n")
    b.set_pos(0)
    keys("x")
    assert_buf "❙oc❙\ntext\n"
  end

  # 0 (and h) onto marks at the start of a line: the line's first visible
  # char, not the end of the line above
  def test_line_start_with_marks
    b = setup_text("intro\n◼ Title here\n⦁bold⦁ word\n╱it╱ x\n")
    [["Title", "T"], ["word", "b"], ["x", "i"]].each do |from, want|
      b.set_pos(b.to_s.index(from) + 1)
      keys("l") # the previous position, as in use: on the line
      keys("0")
      assert_eq want, b[b.pos], "0 from #{from}"
      keys("h")
      assert_eq want, b[b.pos], "h at the line start from #{from}"
    end
  end

  def test_j_k_keep_the_visible_column
    b = setup_text("⦁abc⦁ def\nabcdefgh\n")
    b.set_pos(b.to_s.index("d"))
    keys("j")
    assert_eq "e", b[b.pos], "visible column 4 on the line below"
    keys("k")
    assert_eq "d", b[b.pos]
  end

  def test_typing_at_the_edges_of_a_bold_word
    b = setup_text("a⦁bold⦁ c\n")
    b.set_pos(b.to_s.index("b"))
    keys("i")
    type("X")
    keys("esc")
    assert_buf "a⦁Xbold⦁ c\n"
    b.set_pos(b.to_s.index(" "))
    keys("i")
    type("Y")
    keys("esc")
    assert_buf "a⦁Xbold⦁Y c\n"
  end

  def test_deletes_keep_the_marks_of_the_text_left
    b = setup_text("a ⦁bold⦁ c\n")
    b.set_pos(b.to_s.index("b"))
    keys("x")
    assert_buf "a ⦁old⦁ c\n"
    # a range with only the opening mark: the mark stays
    b.set_pos(0)
    keys("v")
    b.set_pos(b.to_s.index("l"))
    keys("d")
    assert_buf "⦁d⦁ c\n"
    # nothing left between the marks: the pair goes
    b.set_pos(b.to_s.index("d"))
    keys("x")
    assert_buf " c\n"
  end

  def test_x_leaves_an_empty_pair_elsewhere_on_the_line
    b = setup_text("Use ⟦⟧ for ⦁links⦁: foo bar\n")
    b.set_pos(b.to_s.index("bar"))
    keys("x")
    assert_buf "Use ⟦⟧ for ⦁links⦁: foo ar\n"
  end

  # A reload from disk is not the user's delete: no hidden-markup adjusting
  def test_reload_applies_the_file_as_it_is
    b = setup_text("Intro\n◼◼ Sub\ntext ⦁b⦁ more\n")
    b.revert_by_diff("Intro\n◼ Sub\ntext ⦁b⦁ more\n")
    assert_buf "Intro\n◼ Sub\ntext ⦁b⦁ more\n"
    b.revert_by_diff("Intro\n◼ Sub\ntext ⦁⦁ more\n")
    assert_buf "Intro\n◼ Sub\ntext ⦁⦁ more\n"
    b.update_content("Intro\n◼ Sub\ntext  more\n")
    assert_buf "Intro\n◼ Sub\ntext  more\n"
  end

  def test_a_range_with_both_marks_deletes_them
    b = setup_text("x ⦁bo⦁ y\n")
    b.set_pos(b.to_s.index("⦁") - 1)
    keys("v")
    b.set_pos(b.to_s.rindex("⦁"))
    keys("d")
    assert_buf "x y\n"
  end

  def test_backspace_onto_a_mark_deletes_the_visible_char
    b = setup_text("⦁ab⦁cd\n")
    b.set_pos(b.to_s.index("c"))
    keys("i backspace esc")
    assert_buf "⦁a⦁cd\n"
  end

  def test_style_bold_hides_the_new_marks
    b = setup_text("hello world\n")
    b.set_pos(6)
    keys("v")
    b.set_pos(10)
    keys(", t b")
    vma.buf.view.handle_deltas
    assert_buf "hello ⦁world⦁\n"
    assert hidden_tag_at?(b, 6) && hidden_tag_at?(b, 12), "the new marks are hidden"
    assert !hidden_tag_at?(b, 7)
  end

  def test_toggling_keeps_the_text_and_saves_the_same_bytes
    Dir.mktmpdir("vma-hpt-") do |dir|
      fn = File.join(dir, "n.txt")
      text = "❙T❙\n◼ Head\na ⦁b⦁ ⟦sh:Run|echo hi⟧ ⟦file⟧\n"
      File.write(fn, text)
      jump_to_file(fn)
      b = vma.buf
      act("style.markup.toggle")
      assert_eq true, b.hpt_hidden
      assert_eq text, b.to_s
      b.save
      assert_eq text, File.read(fn)
      act("style.markup.toggle")
      assert_eq false, b.hpt_hidden
      assert_eq text, b.to_s
      assert_eq b.size, b.view.buffer.char_count
    end
  end

  def test_plain_text_and_clipboard
    assert_eq "a b c Run", hpt_plain_text("a ⦁b⦁ ╱c╱ ⟦sh:Run|make⟧")
    assert_eq "Title\nHead\nfile", hpt_plain_text("❙Title❙\n◼ Head\n⟦file⟧")
    b = setup_text("x ⦁bold⦁ y\n")
    b.set_pos(0)
    keys("y y")
    assert_eq "x ⦁bold⦁ y\n", vma.registers['"'].text, "the register keeps the marks"
  end

  def test_parse_sh
    assert_eq({ label: "Run tests", command: "make test", cwd: nil }, hpt_parse_sh("Run tests|make test"))
    assert_eq({ label: "Log", command: "git log | head -3", cwd: nil }, hpt_parse_sh("Log|git log | head -3"))
    assert_eq({ label: "B", command: "make", cwd: "/tmp" }, hpt_parse_sh("B|make|/tmp"))
    assert_eq({ label: "B", command: "make", cwd: "~/x" }, hpt_parse_sh("B|make|~/x"))
    assert_eq({ label: "B", command: "make", cwd: "./sub" }, hpt_parse_sh("B|make|./sub"))
    assert_eq({ label: "B", command: "make", cwd: "my dir" }, hpt_parse_sh("B|make|cwd=my dir"))
    assert_eq({ label: "S", command: "ls | /usr/bin/sort", cwd: nil }, hpt_parse_sh("S|ls | /usr/bin/sort|cwd="))
    assert_eq({ label: "S", command: "ls | /usr/bin/sort", cwd: nil }, hpt_parse_sh("S|ls | /usr/bin/sort|"))
    assert_eq({ label: "make", command: "make", cwd: nil }, hpt_parse_sh("make"))
  end

  # ── buttons ──
  def with_handler
    calls = []
    old = $hpt_link_handlers&.[]("sh")
    hpt_register_link_handler("sh", proc { |kind, info, b| calls << [kind, info, b] })
    yield calls
  ensure
    old ? hpt_register_link_handler("sh", old) : hpt_unregister_link_handler("sh")
  end

  def test_buttons_are_drawn_and_one_char
    with_handler do |calls|
      b = setup_text("go ⟦sh:Run|echo a | cat|/tmp⟧ end\n")
      at = b.to_s.index("⟦")
      assert_eq 1, (b.hpt_buttons || []).size
      _anchor, btn = b.hpt_buttons[0]
      assert_eq "Run", btn.label
      assert_eq b.size, b.view.buffer.char_count, "GTK buffer length = Buffer length"
      assert b.view.buffer.get_iter_at(offset: at).child_anchor, "anchor in place of ⟦"
      # the cursor steps over the button as over one char
      b.set_pos(at - 1)
      keys("l")
      assert_eq at, b.pos
      keys("l")
      assert_eq b.to_s.index(" end"), b.pos
      # the command shows while the cursor is on the button
      b.set_pos(at)
      hpt_update_command_hint(b)
      assert_eq "$ echo a | cat   (in /tmp)", hpt_command_hint.text
      # enter runs it
      keys("enter")
      assert_eq 1, calls.size
      assert_eq "sh", calls[0][0]
      assert_eq({ label: "Run", command: "echo a | cat", cwd: "/tmp" }, calls[0][1])
      # x deletes the whole link; undo brings it back
      b.set_pos(at)
      keys("x")
      assert_buf "go  end\n"
      keys("u")
      vma.buf.view.handle_deltas
      drain_idle
      assert_buf "go ⟦sh:Run|echo a | cat|/tmp⟧ end\n"
      assert_eq 1, b.hpt_buttons.count { |a, _| !a.deleted? }, "the button is drawn again"
    end
  end

  def test_command_overlay_follows_a_mouse_move
    with_handler do
      b = setup_text("go ⟦sh:Run|make⟧ end\n")
      b.set_pos(b.to_s.index("⟦"))
      hpt_update_command_hint(b)
      assert_eq "$ make", hpt_command_hint.text
      assert hpt_command_hint.widget.visible?
      # a click elsewhere (VSourceView's click handler calls hpt_cursor_moved)
      b.set_pos(0)
      hpt_cursor_moved(b)
      assert hpt_command_hint.text.nil?
      assert !hpt_command_hint.widget.visible?, "the overlay goes"
      # a click on hidden link text lands on the button and shows its command
      b.set_pos(b.to_s.index("make"))
      $hpt_mark_last_pos[b.id] = 0
      hpt_cursor_moved(b)
      assert_eq b.to_s.index("⟦"), b.pos
      assert_eq "$ make", hpt_command_hint.text
    end
  end

  def test_l_moves_past_a_button_at_the_end_of_a_line
    with_handler do
      b = setup_text("ab\n⟦sh:X|ls⟧\nmore\n")
      at = b.to_s.index("⟦")
      b.set_pos(at)
      keys("l")
      assert_eq b.to_s.index("\nmore"), b.pos, "on past the hidden link"
      keys("l")
      assert_eq "m", b[b.pos]
      keys("h h")
      assert_eq at, b.pos, "h goes back onto the button"
    end
  end

  def test_button_without_the_terminal_module_is_dimmed
    old = $hpt_link_handlers&.delete("sh")
    b = setup_text("⟦sh:Run|echo a⟧\n")
    _a, btn = b.hpt_buttons[0]
    assert btn.css_classes.include?("hpt-button-disabled"), btn.css_classes.inspect
    b.set_pos(0)
    keys("enter")
    assert vma.message_history.last.to_s.include?("Terminal module") rescue nil
  ensure
    hpt_register_link_handler("sh", old) if old
  end

  def test_easy_jump_labels_buttons
    b = setup_text("◼ Head\nsome words ⟦sh:Run|echo a⟧ more\n")
    ej = EasyJump.new
    marks = ej.instance_variable_get(:@easy_jump_wsmarks)
    assert marks.include?(b.to_s.index("⟦")), marks.inspect
    assert marks.none? { |p| b.hpt_hidden_at?(p) }, "no label on hidden text"
    vma.kbd.remove_keyhandling_override
    ej.easy_jump_draw rescue nil
  ensure
    vma.kbd.remove_keyhandling_override
    vma.gui.clear_overlay rescue nil
  end

  def test_button_edit_writes_an_unambiguous_link
    assert_eq "⟦sh:Run|make test⟧", hpt_button_link("sh", "Run", "make test", "")
    assert_eq "⟦sh:B|make|cwd=/tmp⟧", hpt_button_link("sh", "B", "make", "/tmp")
    assert_eq "⟦sh!:S|ls | /usr/bin/sort|cwd=⟧", hpt_button_link("sh!", "S", "ls | /usr/bin/sort", "")
    b = setup_text("x ⟦sh:Run|make⟧ y\n")
    at = b.to_s.index("⟦")
    hpt_set_button(b, at, b.to_s.index("⟧") + 1, "sh", "Build", "make all", "~/src")
    drain_idle
    assert_buf "x ⟦sh:Build|make all|cwd=~/src⟧ y\n"
    _a, btn = b.hpt_buttons.find { |a, _| !a.deleted? }
    assert_eq "Build", btn.label
  end

  def test_comma_slash_toggles_hidden_markup
    b = vma.buf
    b.set_content("a ⦁b⦁\n")
    b.set_language("hyperplaintext")
    keys(", /")
    assert_eq true, b.hpt_hidden
    keys(", /")
    assert_eq false, b.hpt_hidden
  end

  # C , / is remembered per file (hpt_hidden.json): the file opens in that mode
  def test_mode_is_remembered_per_file
    Dir.mktmpdir do |dir|
      path = "#{dir}/notes.txt"
      File.write(path, "a ⦁b⦁\n")
      b = open_new_file(path)
      drain_idle
      assert_eq "hyperplaintext", b.lang
      assert !b.hpt_hidden, "not toggled yet: cnf.hpt.hide_markup (off)"
      keys(", /")
      assert_eq true, b.hpt_hidden
      assert_eq true, JSON.parse(File.read(hpt_modes_path))[File.realpath(path)]
      vma.buffers.close_buffer(b.id)
      b = open_new_file(path)
      poll_until(timeout: 5, interval: 0.05) { b.hpt_hidden } # set from an idle callback
      assert_eq true, b.hpt_hidden, "opens with the markup hidden again"
      keys(", /")
      assert_eq false, b.hpt_hidden
      vma.buffers.close_buffer(b.id)
      old = cnf.hpt.hide_markup!
      cnf.hpt.hide_markup = true
      begin
        b = open_new_file(path)
        drain_idle
        assert !b.hpt_hidden, "shown as remembered, over cnf.hpt.hide_markup"
        vma.buffers.close_buffer(b.id)
      ensure
        cnf.hpt.hide_markup = old
      end
    end
  end

  def test_status_badge_follows_the_buffer
    setup_text("a ⦁b⦁\n")
    hpt_update_status(vma.buf)
    ind = vma.gui.instance_variable_get(:@status_indicators)
    assert_eq "HPT", ind[:hpt]&.text
    act("style.markup.toggle")
    assert_eq false, vma.buf.hpt_hidden
    assert ind[:hpt].nil?, "gone with the markup shown"
  end

  def test_shift_picker_is_shown
    setup_text("x\n") # hidden markup in use: its after-action watch is on
    b = vma.buf
    b.hpt_hidden = false
    b.set_pos(0)
    keys("i shift")
    assert_mode :hptchars
    w = hpt_char_picker.widget
    assert w.visible?, "the picker is shown"
    assert hpt_char_picker.text.include?("d ⦁"), hpt_char_picker.text.to_s
    assert w.parent, "in the column's overlay"
    keys("esc")
    assert_mode :insert
    assert !w.visible?, "hidden after esc"
    keys("esc")
  end

  def test_shift_picker_inserts_markup_chars
    b = vma.buf
    b.set_content("ab\n")
    b.set_pos(1)
    keys("i")
    act("style.char.pick")
    assert_mode :hptchars
    keys("d")
    assert_mode :insert
    assert_buf "a⦁b\n"
    act("style.char.pick")
    keys("j") # ⟦sh:|⟧: the cursor where the label goes
    assert_buf "a⦁⟦sh:⟧b\n"
    type("L")
    keys("esc")
    assert_buf "a⦁⟦sh:L⟧b\n"
  end
end
