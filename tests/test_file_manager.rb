require "tmpdir"

class TestFileManager < VmaTest
  def test_sort_mtime_orders_directories_too
    Dir.mktmpdir("vimamsa-fexp-") do |dir|
      older = File.join(dir, "older_dir")
      newer = File.join(dir, "newer_dir")
      afile = File.join(dir, "afile.txt")
      bfile = File.join(dir, "bfile.txt")

      Dir.mkdir(older)
      sleep 1
      Dir.mkdir(newer)
      File.write(afile, "a")
      sleep 1
      File.write(bfile, "b")

      fm = Vimamsa::FileManager.new
      fm.dir_to_buf(dir)
      fm.sort_mtime

      lines = vma.buf.to_s.lines.map(&:chomp)
      dir_lines = lines[3, 2]
      file_lines = lines[6, 2]

      assert_eq ["newer_dir", "older_dir"], dir_lines, "directories should be sorted by mtime descending"
      assert_eq ["bfile.txt", "afile.txt"], file_lines, "files should remain sorted by mtime descending"
    end
  end

  # FileManager.cur used to raise NameError (uninitialized class variable @@cur)
  # when the file selector had never been opened, crashing any action that
  # called it.
  def test_cur_is_nil_before_file_selector_is_opened
    without_current_filemanager {
      assert_eq nil, Vimamsa::FileManager.cur, "cur should be nil, not raise"
    }
  end

  def test_with_cur_does_not_yield_when_no_file_manager
    without_current_filemanager {
      yielded = false
      ret = Vimamsa::FileManager.with_cur { |fm| yielded = true }
      assert !yielded, "block should not run without an open file selector"
      assert_eq nil, ret
    }
  end

  def test_with_cur_yields_the_current_file_manager
    fm = Vimamsa::FileManager.new
    prev = Vimamsa::FileManager.cur
    Vimamsa::FileManager.class_variable_set(:@@cur, fm)
    begin
      assert_eq fm, Vimamsa::FileManager.with_cur { |x| x }
    ensure
      Vimamsa::FileManager.class_variable_set(:@@cur, prev)
    end
  end

  # --- Preview -------------------------------------------------------------

  def test_preview_shows_beginning_of_file_without_opening_it
    with_fexp_dir do |dir, fm|
      File.write(File.join(dir, "a.txt"), "alpha first line\n" + "x\n" * 600)
      File.write(File.join(dir, "b.rb"), "puts :beta\n")
      fm.dir_to_buf(dir)
      goto_name(fm, "a.txt")
      nbufs = bufs.list.size
      fm.toggle_preview
      begin
        assert vma.gui.two_column, "preview should switch to two columns"
        pb = fm.preview_buf
        assert pb, "preview buffer"
        info = pb.to_s.lines[0]
        assert_match_re(/\A\d{4}-\d\d-\d\d \d\d:\d\d  1\.2 KB \(1217 bytes\)\n\z/, info, "first row: date and size")
        assert_eq File.mtime(File.join(dir, "a.txt")).strftime("%Y-%m-%d %H:%M"), info[0, 16]
        assert preview_body(pb).start_with?("alpha first line"), "then the file's start: #{pb.to_s[0, 60].inspect}"
        assert pb.to_s.lines.size <= Vimamsa::FileManager::PREVIEW_MAX_LINES + 2, "only the beginning"
        assert_eq nil, bufs.get_buffer_by_filename(File.join(dir, "a.txt")), "file must not be opened"
        assert_eq vma.gui.buffers[pb.id], vma.gui.windows[2][:sw].child, "preview in column 2"
        assert_eq fm_buf(fm), vma.buf, "the file list stays current"

        goto_name(fm, "b.rb")
        assert_eq "puts :beta\n", preview_body(pb), "preview follows the cursor"
        assert pb.to_s.lines[0].include?("11 bytes"), pb.to_s.lines[0]
        assert_eq nbufs + 1, bufs.list.size, "one preview buffer, reused"
      ensure
        fm.close_preview
      end
      assert_eq nil, fm.preview_buf
      assert !fm.preview?
    end
  end

  def test_preview_binary_and_directory
    with_fexp_dir do |dir, fm|
      File.binwrite(File.join(dir, "bin.dat"), "\x00\x01\xff\xfe" * 10)
      Dir.mkdir(File.join(dir, "sub"))
      File.write(File.join(dir, "sub", "inner.txt"), "i")
      fm.dir_to_buf(dir)
      fm.toggle_preview
      begin
        goto_name(fm, "bin.dat")
        assert preview_body(fm.preview_buf).start_with?("[binary file, 40 bytes]"), fm.preview_buf.to_s.inspect
        goto_name(fm, "sub")
        assert_eq "inner.txt\n", preview_body(fm.preview_buf)
        assert fm.preview_buf.to_s.lines[0].end_with?("  1 entry\n"), fm.preview_buf.to_s.lines[0]
      ensure
        fm.close_preview
      end
    end
  end

  # --- Deleting a visual range -----------------------------------------------

  def test_selected_files_from_visual_range
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3 f4].each { |f| File.write(File.join(dir, f), f) }
      fm.dir_to_buf(dir)
      goto_name(fm, "f2")
      keys("v j")
      begin
        assert fm_buf(fm).visual_mode?, "visual mode in the file list"
        assert_eq [File.join(dir, "f2"), File.join(dir, "f3")], fm.selected_files
      ensure
        fm_buf(fm).end_visual_mode
      end
    end
  end

  # --- Marking for deletion ("d", then enter) --------------------------------

  def test_d_marks_and_moves_down
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3].each { |f| File.write(File.join(dir, f), f) }
      open_dir(fm, dir)
      goto_name(fm, "f1")
      text = fm_buf(fm).to_s.dup
      keys("d d")
      assert_eq [File.join(dir, "f1"), File.join(dir, "f2")], fm.marked
      assert_eq "f3\n", fm_buf(fm).get_current_line, "cursor moved to the line below each time"
      goto_name(fm, "f1")
      keys("d")
      assert_eq [File.join(dir, "f2")], fm.marked, "d again unmarks"
      assert_eq text, fm_buf(fm).to_s, "the list text is not changed"
      assert_eq %w[f1 f2 f3], Dir.children(dir).sort, "nothing deleted before enter"
    end
  end

  def test_visual_d_marks_selected_lines
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3 f4].each { |f| File.write(File.join(dir, f), f) }
      open_dir(fm, dir)
      text = fm_buf(fm).to_s.dup
      goto_name(fm, "f2")
      keys("v j d")
      assert !fm_buf(fm).visual_mode?, "visual mode ended"
      assert_eq [File.join(dir, "f2"), File.join(dir, "f3")], fm.marked
      assert_eq text, fm_buf(fm).to_s, "V d in the file list marks, it does not delete text"
    end
  end

  def test_enter_with_marks_asks_then_deletes
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3].each { |f| File.write(File.join(dir, f), f) }
      open_dir(fm, dir)
      goto_name(fm, "f1")
      keys("d j d")
      asked = nil
      list = nil
      with_confirm_stub(proc { |title, cb, l| asked = title; list = l }) {
        keys("enter")
      }
      assert asked, "enter asks before deleting"
      assert asked.include?("Delete 2 marked files"), asked
      assert_eq ["f1", "f3"], list, "the files are listed in the dialog"
      assert_eq %w[f1 f2 f3], Dir.children(dir).sort, "nothing deleted before the answer"
      assert_eq fm_buf(fm), vma.buf, "enter did not open a file"

      fm.delete_file_confirmed
      assert_eq ["f2"], Dir.children(dir)
      assert_eq [], fm.marked, "marks cleared after deleting"
    end
  end

  def test_delete_keeps_cursor_on_same_entry
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3 f4 f5].each { |f| File.write(File.join(dir, f), f) }
      open_dir(fm, dir)
      goto_name(fm, "f1")
      keys("d d")              # mark f1, f2; cursor on f3
      goto_name(fm, "f4")
      lnum = fm_buf(fm).lpos
      with_confirm_stub(proc { |title, cb| cb.call }) { keys("enter") }
      assert_eq %w[f3 f4 f5], Dir.children(dir).sort
      assert_eq "f4\n", fm_buf(fm).get_current_line, "cursor stays on the same file"
      assert_eq lnum - 2, fm_buf(fm).lpos
      lines = fm_buf(fm).to_s.lines.map(&:chomp)
      assert !lines.include?("f1") && !lines.include?("f2"), "deleted lines removed: #{lines.inspect}"
      assert lines.include?("f3") && lines.include?("f5")
      assert !fm_buf(fm).unsaved_changes?, "the list is not shown as modified"
    end
  end

  def test_delete_of_file_under_cursor_moves_to_next
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3].each { |f| File.write(File.join(dir, f), f) }
      open_dir(fm, dir)
      goto_name(fm, "f2")
      keys("d")                # cursor moves to f3
      goto_name(fm, "f2")
      with_confirm_stub(proc { |title, cb| cb.call }) { keys("enter") }
      assert_eq "f3\n", fm_buf(fm).get_current_line
    end
  end

  # 2x1 PNG
  PNG_2X1 = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGP4zwAE/wEHAAH/4iOeWQAAAABJRU5ErkJggg==".unpack1("m")

  def test_preview_image
    with_fexp_dir do |dir, fm|
      File.binwrite(File.join(dir, "pic.png"), PNG_2X1)
      File.write(File.join(dir, "t.txt"), "text\n")
      fm.dir_to_buf(dir)
      goto_name(fm, "pic.png")
      fm.toggle_preview
      begin
        pb = fm.preview_buf
        assert_eq 1, pb.images.size, "image shown in the preview"
        assert_eq File.join(dir, "pic.png"), pb.images[0][:path]
        assert pb.to_s.lines[0].end_with?("#{PNG_2X1.bytesize} bytes  2 x 1 px\n"), pb.to_s.inspect
        assert_eq fm_buf(fm), vma.buf, "the file list stays current"
        goto_name(fm, "t.txt")
        assert_eq "text\n", preview_body(pb)
        assert_eq 0, pb.images.size, "image gone when moving on"
      ensure
        fm.close_preview
      end
    end
  end

  def test_confirm_lists_all_marked_files
    with_fexp_dir do |dir, fm|
      names = (1..40).map { |i| format("f%02d", i) }
      names.each { |f| File.write(File.join(dir, f), f) }
      open_dir(fm, dir)
      goto_name(fm, "f01")
      keys((["d"] * 40).join(" "))
      list = nil
      with_confirm_stub(proc { |title, cb, l| list = l }) { keys("enter") }
      assert_eq names, list, "all files, also when the list is long"
    end
  end

  def test_confirm_dialog_list_is_browsable
    Vimamsa::PopupFormGenerator.reset_popup_queue
    items = (1..40).map { |i| "file#{i}" }
    called = false
    params = { "title" => "Delete?", "inputs" => { "yes_btn" => { :label => "Yes", :type => :button, :default_focus => true } },
               :callback => proc { called = true }, "list" => items }
    pf = Vimamsa::PopupFormGenerator.new(params)
    pf.run
    begin
      drain_idle
      assert_eq 40, pf.list_tree.model.iter_n_children(nil), "every item is in the list"
      assert_eq 0, pf.list_selected_index
      keys("down down")
      assert_eq 2, pf.list_selected_index
      keys("pagedown pagedown pagedown pagedown pagedown")
      assert_eq 39, pf.list_selected_index, "clamped to the last item"
      keys("pageup up")
      assert_eq 28, pf.list_selected_index
      keys("enter")
      assert called, "enter still answers the dialog"
    ensure
      pf.close if !pf.instance_variable_get(:@window).destroyed?
    end
  end

  def test_open_in_two_columns_uses_other_column
    with_fexp_dir do |dir, fm|
      File.write(File.join(dir, "f1"), "hello\n")
      File.write(File.join(dir, "f2"), "world\n")
      vma.gui.set_two_column
      open_dir(fm, dir)
      fmb = fm_buf(fm)
      fm_win = vma.gui.active_window[:id]
      goto_name(fm, "f1")
      keys("enter")
      other = fm_win == 1 ? 2 : 1
      assert_eq File.join(dir, "f1"), vma.buf.fname, "file opened and current"
      assert_eq other, vma.gui.active_window[:id], "in the other column"
      assert bufs.get_buffer_by_id(fmb.id), "file list buffer kept"
      assert_eq vma.gui.buffers[fmb.id], vma.gui.windows[fm_win][:sw].child, "file list still shown"
      f1 = vma.buf

      # Back to the list: the next file replaces the first one in the other column
      vma.gui.set_active_window(fm_win)
      goto_name(fm, "f2")
      keys("enter")
      assert_eq File.join(dir, "f2"), vma.buf.fname
      assert_eq other, vma.gui.active_window[:id]
      assert_eq vma.gui.buffers[fmb.id], vma.gui.windows[fm_win][:sw].child
      vma.buf.close
      f1.close
    end
  end

  # --- Git status ----------------------------------------------------------------

  def test_git_untracked_files_are_marked
    return skip("git not installed") if !system("git --version > /dev/null 2>&1")
    with_fexp_dir do |dir, fm|
      system("git", "-C", dir, "init", "-q") or raise "git init"
      Dir.mkdir(File.join(dir, "tdir"))
      Dir.mkdir(File.join(dir, "udir"))
      { "tracked.txt" => "t", "untracked.txt" => "u", "tdir/in.txt" => "i", "udir/x.txt" => "x" }.each { |f, c|
        File.write(File.join(dir, f), c)
      }
      system("git", "-C", dir, "add", "tracked.txt", "tdir/in.txt") or raise "git add"
      open_dir(fm, dir)
      assert_eq Set["tracked.txt", "tdir"], fm.git_tracked
      assert fm_buf(fm).to_s.lines[0].include?("(git: untracked in italics)"), fm_buf(fm).to_s.lines[0]
      assert_eq [false, true, false, true], %w[tdir udir tracked.txt untracked.txt].map { |n| line_untracked_tag?(fm, n) },
                "tag on the untracked lines only"

      fm.toggle_preview
      begin
        goto_name(fm, "untracked.txt")
        assert fm.preview_buf.to_s.lines[0].end_with?("  git: untracked\n"), fm.preview_buf.to_s.lines[0]
        goto_name(fm, "tracked.txt")
        assert fm.preview_buf.to_s.lines[0].end_with?("  git: tracked\n"), fm.preview_buf.to_s.lines[0]
      ensure
        fm.close_preview
      end
    end
  end

  def test_no_git_info_outside_a_repo
    with_fexp_dir do |dir, fm|
      File.write(File.join(dir, "f1"), "x")
      open_dir(fm, dir)
      assert_eq nil, fm.git_tracked
      assert_eq "#{dir}\n", fm_buf(fm).to_s.lines[0]
      assert !line_untracked_tag?(fm, "f1")
    end
  end

  def test_enter_without_marks_opens_file
    with_fexp_dir do |dir, fm|
      File.write(File.join(dir, "f1"), "hello\n")
      vma.gui.set_one_column
      open_dir(fm, dir)
      fmb = fm_buf(fm)
      goto_name(fm, "f1")
      asked = false
      with_confirm_stub(proc { |*a| asked = true }) { keys("enter") }
      assert !asked
      assert_eq File.join(dir, "f1"), vma.buf.fname
      assert_eq nil, bufs.get_buffer_by_id(fmb.id), "one column: the file list is closed"
      vma.buf.close
    end
  end

  def test_delete_confirmed_removes_all_selected
    with_fexp_dir do |dir, fm|
      %w[f1 f2 f3].each { |f| File.write(File.join(dir, f), f) }
      fm.dir_to_buf(dir)
      fm.instance_variable_set(:@files_to_delete, [File.join(dir, "f1"), File.join(dir, "f3")])
      fm.delete_file_confirmed
      assert_eq ["f2"], Dir.children(dir)
      assert !fm_buf(fm).to_s.include?("f1"), "list refreshed"
    end
  end

  def test_delete_takes_the_history
    saved = [cnf.history.enabled!, cnf.history.location!]
    cnf.history.enabled = true
    cnf.history.location = "beside"
    with_fexp_dir do |dir, fm|
      path = File.join(dir, "n.txt")
      File.write(path, "abc\n")
      b = Buffer.new(read_file_with_format(path)[0], path)
      b.add_change(ChangeSet.insert(0, "x"))
      b.save
      hist = File.join(dir, ".vimamsa", "n.txt.hist")
      assert File.exist?(hist)
      fm.dir_to_buf(dir)
      fm.instance_variable_set(:@files_to_delete, [path])
      fm.delete_file_confirmed
      assert !File.exist?(hist), "a new n.txt starts without the old history"
    end
  ensure
    cnf.history.enabled, cnf.history.location = saved if saved
  end

  private

  def with_fexp_dir
    Dir.mktmpdir("vimamsa-fexp-") do |dir|
      fm = Vimamsa::FileManager.new
      prev = Vimamsa::FileManager.cur
      two_col = vma.gui.two_column
      Vimamsa::FileManager.class_variable_set(:@@cur, fm)
      begin
        yield File.realpath(dir), fm
      ensure
        fm.close_preview
        b = fm_buf(fm)
        b.close if b && bufs.get_buffer_by_id(b.id)
        Vimamsa::FileManager.class_variable_set(:@@cur, prev)
        vma.gui.set_one_column if !two_col
      end
    end
  end

  # Replace Gui.confirm (a popup) for the duration of the block
  def with_confirm_stub(stub)
    orig = Gui.method(:confirm)
    Gui.define_singleton_method(:confirm) { |title, callback, param: nil, list: nil| stub.call(title, callback, list) }
    begin
      yield
    ensure
      Gui.define_singleton_method(:confirm, orig)
    end
  end

  # As the file.explorer action does: the list in its own key mode
  def open_dir(fm, dir)
    fm.dir_to_buf(dir)
    vma.kbd.set_mode(:file_exp)
  end

  # The preview without its first row (date and size)
  def preview_body(pb)
    pb.to_s.lines[1..].join
  end

  def assert_match_re(re, str, msg = "")
    assert str.match?(re), "#{msg}: #{str.inspect} !~ #{re.inspect}"
  end

  def line_untracked_tag?(fm, name)
    b = fm_buf(fm)
    lnum = b.to_s.lines.index("#{name}\n")
    vbuf = vma.gui.buffers[b.id].buffer
    tag = vbuf.tag_table.lookup("fexp_untracked")
    return false if tag.nil?
    vbuf.get_iter_at(:offset => b.line_range(lnum, 1).begin + 1).has_tag?(tag)
  end

  def fm_buf(fm)
    fm.instance_variable_get(:@buf)
  end

  def goto_name(fm, name)
    b = fm_buf(fm)
    lnum = b.to_s.lines.index("#{name}\n")
    raise "#{name} not in file list" if lnum.nil?
    b.set_line_and_column_pos(lnum, 0)
  end

  # Run blk with no file selector open (@@cur = nil), restoring it afterwards.
  def without_current_filemanager
    prev = Vimamsa::FileManager.cur
    Vimamsa::FileManager.class_variable_set(:@@cur, nil)
    begin
      yield
    ensure
      Vimamsa::FileManager.class_variable_set(:@@cur, prev)
    end
  end
end
