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
      File.write(File.join(dir, "a.txt"), "alpha first line\n" + "x\n" * 500)
      File.write(File.join(dir, "b.rb"), "puts :beta\n")
      fm.dir_to_buf(dir)
      goto_name(fm, "a.txt")
      nbufs = bufs.list.size
      fm.toggle_preview
      begin
        assert vma.gui.two_column, "preview should switch to two columns"
        pb = fm.preview_buf
        assert pb, "preview buffer"
        assert pb.to_s.start_with?("alpha first line"), "preview shows the file's start: #{pb.to_s[0, 40].inspect}"
        assert pb.to_s.lines.size <= Vimamsa::FileManager::PREVIEW_MAX_LINES + 2, "only the beginning"
        assert_eq nil, bufs.get_buffer_by_filename(File.join(dir, "a.txt")), "file must not be opened"
        assert_eq vma.gui.buffers[pb.id], vma.gui.windows[2][:sw].child, "preview in column 2"
        assert_eq fm_buf(fm), vma.buf, "the file list stays current"

        goto_name(fm, "b.rb")
        assert_eq "puts :beta\n", pb.to_s, "preview follows the cursor"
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
        assert fm.preview_buf.to_s.start_with?("[binary file, 40 bytes]"), fm.preview_buf.to_s.inspect
        goto_name(fm, "sub")
        assert_eq "inner.txt\n", fm.preview_buf.to_s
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
      with_confirm_stub(proc { |title, cb| asked = title }) {
        keys("enter")
      }
      assert asked, "enter asks before deleting"
      assert asked.include?("Delete 2 marked files"), asked
      assert asked.include?("f1") && asked.include?("f3"), asked
      assert_eq %w[f1 f2 f3], Dir.children(dir).sort, "nothing deleted before the answer"
      assert_eq fm_buf(fm), vma.buf, "enter did not open a file"

      fm.delete_file_confirmed
      assert_eq ["f2"], Dir.children(dir)
      assert_eq [], fm.marked, "marks cleared after deleting"
    end
  end

  def test_enter_without_marks_opens_file
    with_fexp_dir do |dir, fm|
      File.write(File.join(dir, "f1"), "hello\n")
      fm.dir_to_buf(dir)
      goto_name(fm, "f1")
      asked = false
      with_confirm_stub(proc { |*a| asked = true }) { keys("enter") }
      assert !asked
      assert_eq File.join(dir, "f1"), vma.buf.fname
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
    Gui.define_singleton_method(:confirm) { |title, callback, param: nil| stub.call(title, callback) }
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
