require "tmpdir"
require "fileutils"

# Buffer#save reports what happened: true when the file was written, false when
# writing failed. A failed save leaves the buffer modified, keeps the autosave,
# doesn't run the :file_saved hook, and doesn't truncate the file on disk.
class TestSave < VmaTest
  def make_file(content = "on disk\n", name = "note.txt")
    @dir = Dir.mktmpdir("vma_save_test")
    path = File.join(@dir, name)
    File.write(path, content)
    open_new_file(path)
    drain_idle
    [vma.buf, path]
  end

  def cleanup
    return if @dir.nil?
    FileUtils.chmod_R("u+w", @dir) rescue nil
    FileUtils.remove_entry(@dir, true)
    @dir = nil
  end

  def edit(b, text)
    b.set_content(text)
    b.instance_variable_set(:@t_modified, Time.now)
  end

  def last_message
    $vmag.instance_variable_get(:@minibuf_messages).first.to_s
  end

  # Count :file_saved hook calls during the block
  def file_saved_calls
    calls = 0
    n = (hook[:file_saved] || []).size
    hook.register(:file_saved, proc { |_b| calls += 1 })
    yield
    calls
  ensure
    hook[:file_saved].slice!(n..)
  end

  def test_save_writes_and_returns_true
    b, path = make_file
    edit(b, "new text\n")
    assert_eq true, b.save
    assert_eq "new text\n", File.read(path)
    assert(!b.unsaved_changes?, "buffer should be unmodified after a save")
  ensure
    cleanup
  end

  def test_failed_save_keeps_buffer_modified
    b, path = make_file
    edit(b, "unsaved edit\n")
    File.chmod(0o444, path)
    apath = b.autosave_path
    File.write(apath, "unsaved edit\n")
    calls = file_saved_calls { assert_eq false, b.save }
    assert(b.unsaved_changes?, "a failed save must leave the buffer modified")
    assert_eq "on disk\n", File.read(path)
    assert(File.exist?(apath), "a failed save must keep the autosave")
    assert_eq 0, calls
    assert(last_message.include?("Could not save"), last_message)
  ensure
    cleanup
  end

  def test_failed_write_leaves_file_whole
    b, path = make_file("original contents\n")
    edit(b, "replacement\n")
    orig = File.singleton_class.instance_method(:rename)
    File.singleton_class.send(:define_method, :rename) { |*_a| raise Errno::ENOSPC }
    begin
      assert_eq false, b.save
    ensure
      File.singleton_class.send(:define_method, :rename, orig)
    end
    assert_eq "original contents\n", File.read(path)
    assert_eq ["note.txt"], Dir.children(@dir), "temp file should be removed"
    assert(b.unsaved_changes?)
  ensure
    cleanup
  end

  def test_save_keeps_mode_symlink_and_hard_link
    b, path = make_file
    File.chmod(0o640, path)
    edit(b, "v2\n")
    assert_eq true, b.save
    assert_eq 0o640, File.stat(path).mode & 0o777

    link = File.join(@dir, "link.txt")
    File.symlink(path, link)
    open_new_file(link)
    drain_idle
    edit(vma.buf, "via link\n")
    assert_eq true, vma.buf.save
    assert(File.symlink?(link), "the symlink should stay a symlink")
    assert_eq "via link\n", File.read(path)

    hard = File.join(@dir, "hard.txt")
    File.link(path, hard)
    edit(vma.buf, "both names\n")
    assert_eq true, vma.buf.save
    assert_eq "both names\n", File.read(hard)
  ensure
    cleanup
  end

  def test_wq_does_not_quit_when_save_fails
    b, path = make_file
    edit(b, "unsaved\n")
    File.chmod(0o444, path)
    quit = false
    orig = Object.instance_method(:exec_action)
    Object.send(:define_method, :exec_action) { |a| a.to_s == "app.quit" ? (quit = true) : orig.bind(self).call(a) }
    begin
      vma.gui.cmd_line.execute("wq")
    ensure
      Object.send(:define_method, :exec_action, orig)
    end
    assert(!quit, ":wq must not quit when the save failed")
    assert(b.unsaved_changes?)
  ensure
    cleanup
  end

  def test_failed_save_as_keeps_old_name
    b, path = make_file
    edit(b, "text\n")
    ro = File.join(@dir, "ro")
    Dir.mkdir(ro)
    File.chmod(0o555, ro)
    b.save_as_callback(File.join(ro, "new.txt"))
    assert_eq path, b.fname
    assert(b.unsaved_changes?)
  ensure
    cleanup
  end

  # A file changed outside the editor since it was opened: saving asks first
  # (overwrite, reload or diff) instead of overwriting the other change
  def test_save_asks_when_changed_outside
    b, path = make_file("mine\n")
    edit(b, "my edit\n")
    File.write(path, "their edit\n")
    shown = nil
    orig = PopupFormGenerator.instance_method(:initialize)
    PopupFormGenerator.send(:define_method, :initialize) { |params = {}| shown = params; orig.bind(self).call(params) }
    run = PopupFormGenerator.instance_method(:run)
    PopupFormGenerator.send(:define_method, :run) { |*_a| self }
    begin
      assert_eq nil, b.save, "not saved yet: asking"
    ensure
      PopupFormGenerator.send(:define_method, :initialize, orig)
      PopupFormGenerator.send(:define_method, :run, run)
    end
    assert shown && shown["inputs"].key?("overwrite_btn"), "asked"
    assert_eq "their edit\n", File.read(path), "not overwritten"
    b.overwrite_changed_callback({ "overwrite_btn" => "submit" })
    assert_eq "my edit\n", File.read(path)
    # saved now: the next save doesn't ask
    edit(b, "again\n")
    assert_eq true, b.save
  ensure
    cleanup
  end

  def test_save_reload_choice
    b, path = make_file("mine\n")
    edit(b, "my edit\n")
    File.write(path, "their edit\n")
    b.overwrite_changed_callback({ "reload_btn" => "submit" })
    assert_eq "their edit\n", b.to_s
    assert_eq "their edit\n", File.read(path)
  ensure
    cleanup
  end

  # The reload button promises undo only when it can keep it: with closed
  # folds the reload clears the undo history
  def test_reload_button_label_with_folds
    b, _path = make_file("a\n{{{ f\nx\n}}}\nb\n")
    b.fold_reset
    assert b.reload_button_label.include?("stay in undo")
    b.fold_record_add(FoldRecord.new(1, "f", "{{{ f\nx\n}}}\n", 3), 2)
    assert b.reload_button_label.include?("clears undo")
  ensure
    cleanup
  end

  # Touched (same content) is not a change
  def test_save_after_touch_does_not_ask
    b, path = make_file("mine\n")
    edit(b, "my edit\n")
    File.utime(Time.now + 10, Time.now + 10, path)
    assert_eq true, b.save
    assert_eq "my edit\n", File.read(path)
  ensure
    cleanup
  end
end
