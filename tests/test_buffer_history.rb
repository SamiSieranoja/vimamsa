require "tmpdir"
require "fileutils"

# The editor's use of the edit history (buffer_history.rb): changes, undo,
# redo and saves are logged to <folder>/.vimamsa/<name>.hist, and a file
# opened with unsaved changes in its history offers to load them. A "restart"
# is a second Buffer on the same file, opened while the first one's edits are
# unsaved (what a crash leaves behind).
class TestBufferHistory < VmaTest
  def setup_history
    @saved_cnf = [cnf.history.enabled!, cnf.history.location!, cnf.history.max_kb!]
    cnf.history.enabled = true
    cnf.history.location = "beside"
    cnf.history.max_kb = 100
    @dir = Dir.mktmpdir("vma_bufhist")
  end

  def teardown_history
    cnf.history.enabled, cnf.history.location, cnf.history.max_kb = @saved_cnf if @saved_cnf
    FileUtils.remove_entry(@dir, true) if @dir
  end

  def file(text, name = "note.txt")
    path = File.join(@dir, name)
    File.write(path, text)
    path
  end

  def open_buf(path)
    Buffer.new(read_file_with_format(path)[0], path)
  end

  def hist_path(path) = File.join(File.dirname(path), ".vimamsa", "#{File.basename(path)}.hist")

  def log_of(path) = HistoryLog.new(hist_path(path))

  # Run block with the popup stubbed: returns the params it would have shown
  # (nil if none)
  def popup_during
    shown = nil
    orig = PopupFormGenerator.instance_method(:run)
    PopupFormGenerator.send(:define_method, :run) { |*_a| $vma_test_popup = @params rescue nil; self }
    orig_init = PopupFormGenerator.instance_method(:initialize)
    PopupFormGenerator.send(:define_method, :initialize) { |params = {}| shown = params; orig_init.bind(self).call(params) }
    yield
    shown
  ensure
    PopupFormGenerator.send(:define_method, :run, orig)
    PopupFormGenerator.send(:define_method, :initialize, orig_init)
  end

  def test_unsaved_changes_offered_and_loaded
    setup_history
    path = file("one\ntwo\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "zero\n"))
    b.new_undo_group
    b.add_change(ChangeSet.replace(9, "two", "TWO"))
    edited = b.to_s.dup
    assert File.exist?(hist_path(path)), "history next to the file"
    assert_eq "one\ntwo\n", File.read(path), "nothing saved"

    b2 = open_buf(path)
    shown = popup_during { b2.check_history_recovery }
    assert shown, "recovery offered"
    b2.history_recovery_callback({ "yes_btn" => "submit" })
    assert_eq edited, b2.to_s
    assert b2.unsaved_changes?, "loaded changes are unsaved"
  ensure
    teardown_history
  end

  def test_discard_keeps_the_file_and_the_steps
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(3, "D"))
    b2 = open_buf(path)
    popup_during { b2.check_history_recovery }
    b2.history_recovery_callback({ "discard_btn" => "submit" })
    assert_eq "abc\n", b2.to_s
    r = log_of(path).restore
    assert_eq "abc\n", r[:text]
    assert_eq 0, r[:unsaved]
    # the discarded change and the step back are both in the history
    assert_eq 2, r[:undo].size
    assert_eq "abcD\n", r[:undo].last.invert.apply(r[:text])
    b3 = open_buf(path)
    assert_eq nil, popup_during { b3.check_history_recovery }, "nothing to offer after discarding"
  ensure
    teardown_history
  end

  def test_save_leaves_nothing_to_recover
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "X"))
    assert_eq true, b.save
    r = log_of(path).restore
    assert_eq "Xabc\n", r[:saved]
    assert_eq 0, r[:unsaved]
    assert_eq :same, log_of(path).file_state(path)
    assert_eq nil, popup_during { open_buf(path).check_history_recovery }
  ensure
    teardown_history
  end

  def test_undo_and_redo_are_logged
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(3, "D"))
    b.new_undo_group
    b.add_change(ChangeSet.insert(4, "E"))
    b.undo
    assert_eq "abcD\n", b.to_s
    assert_eq "abcD\n", log_of(path).restore[:text]
    b.redo
    assert_eq "abcDE\n", log_of(path).restore[:text]
    b.undo
    b.undo
    assert_eq "abc\n", log_of(path).restore[:text]
  ensure
    teardown_history
  end

  # An undo group is one step in the log too, however many changes it has; a
  # group whose changes cancel out leaves no step
  def test_groups_are_steps
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.new_undo_group
    ["x", "y", "z"].each_with_index { |c, i| b.add_change(ChangeSet.insert(i, c)) }
    b.new_undo_group
    r = log_of(path).restore
    assert_eq "xyzabc\n", r[:text]
    assert_eq 1, r[:undo].size
    b.add_change(ChangeSet.insert(0, "Q"))
    b.add_change(ChangeSet.delete(0, "Q"))
    b.new_undo_group
    r = log_of(path).restore
    assert_eq "xyzabc\n", r[:text]
    assert_eq 1, r[:undo].size, "the cancelled group was dropped"
    b.undo
    assert_eq "abc\n", log_of(path).restore[:text]
  ensure
    teardown_history
  end

  # With a fold closed the buffer isn't the file; the log follows the file
  def test_folds
    setup_history
    saved = cnf.fold.start_closed?
    cnf.fold.start_closed = true
    text = "top\n{{{ block\ninside\n}}}\nend\n"
    path = file(text)
    b = open_buf(path)
    assert b.to_s != text, "the fold is closed"
    b.add_change(ChangeSet.insert(0, "new "))
    assert_eq "new " + text, log_of(path).restore[:text]
    b.add_change(ChangeSet.insert(b.to_s.size - 1, "!"))
    assert_eq b.content_for_disk, log_of(path).restore[:text]
  ensure
    cnf.fold.start_closed = saved
    teardown_history
  end

  # Opening and closing a fold is an undo step in the editor and an empty one
  # in the log, so undo stays in step with it
  def test_fold_toggle_and_undo
    setup_history
    saved = cnf.fold.start_closed?
    cnf.fold.start_closed = true
    text = "top\n{{{ block\ninside\n}}}\nend\n"
    path = file(text)
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "A"))
    b.new_undo_group
    b.fold_toggle_at(1) # open
    b.new_undo_group
    assert_eq "A" + text, b.to_s, "the fold is open"
    assert_eq "A" + text, log_of(path).restore[:text]
    b.undo # undoes opening the fold: nothing changes on disk
    assert_eq "A" + text, log_of(path).restore[:text]
    assert_eq "A" + text, b.content_for_disk, "the fold is a fold again"
    b.undo # the insert
    assert_eq text, log_of(path).restore[:text]
    assert_eq text, b.content_for_disk
  ensure
    cnf.fold.start_closed = saved
    teardown_history
  end

  def test_git_exclude
    setup_history
    FileUtils.mkdir_p(File.join(@dir, ".git", "info"))
    $history_git_excluded = nil
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    ex = File.read(File.join(@dir, ".git", "info", "exclude"))
    assert ex.lines.map(&:strip).include?(".vimamsa/"), ex
  ensure
    teardown_history
  end

  def test_history_off
    setup_history
    cnf.history.enabled = false
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    assert !File.exist?(File.join(@dir, ".vimamsa"))
  ensure
    teardown_history
  end

  # The history can't be written: editing goes on, history is off for the buffer
  def test_unwritable_history
    setup_history
    path = file("abc\n")
    File.write(File.join(@dir, ".vimamsa"), "a file, not a directory")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.add_change(ChangeSet.insert(0, "y"))
    assert_eq "yxabc\n", b.to_s
    assert !b.history_enabled?
  ensure
    teardown_history
  end

  # A buffer with changes made before the log was attached, then undone past
  # that point: the log notices and logs the difference as an outside change
  def test_undo_past_the_attach_point
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    cnf.history.enabled = false
    b.add_change(ChangeSet.insert(0, "1")) # not logged
    b.new_undo_group
    cnf.history.enabled = true
    b.add_change(ChangeSet.insert(0, "2")) # attaches, logged
    b.undo
    b.undo                                  # a step the log doesn't have
    assert_eq "abc\n", b.to_s
    b.add_change(ChangeSet.insert(0, "3"))
    assert_eq "3abc\n", log_of(path).restore[:text]
  ensure
    teardown_history
  end
  # ── undo and redo after a restart ──

  # A "restart": the file opened in a new buffer, as on startup
  def reopen(path)
    b = open_buf(path)
    popup_during { b.check_history_recovery }
    b
  end

  def test_undo_after_restart
    setup_history
    path = file("one\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(3, " two"))
    b.save
    b.new_undo_group
    b.add_change(ChangeSet.insert(7, " three"))
    b.save
    b2 = reopen(path)
    assert_eq "one two three\n", b2.to_s
    b2.undo
    assert_eq "one two\n", b2.to_s, "undo goes back past a save"
    b2.undo
    assert_eq "one\n", b2.to_s
    b2.undo # nothing more
    assert_eq "one\n", b2.to_s
    b2.redo
    b2.redo
    assert_eq "one two three\n", b2.to_s
    # the undos and redos are in the log too
    b2.undo
    assert_eq "one two\n", log_of(path).restore[:text]
  ensure
    teardown_history
  end

  def test_redo_after_restart
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(3, "D"))
    b.new_undo_group
    b.add_change(ChangeSet.insert(4, "E"))
    b.undo
    b.save
    b2 = reopen(path)
    assert_eq "abcD\n", b2.to_s
    b2.redo
    assert_eq "abcDE\n", b2.to_s
  ensure
    teardown_history
  end

  def test_restart_then_edit_and_undo
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "1"))
    b.save
    b2 = reopen(path)
    b2.add_change(ChangeSet.insert(0, "2"))
    b2.new_undo_group
    b2.undo
    b2.undo
    assert_eq "abc\n", b2.to_s
    assert_eq "abc\n", log_of(path).restore[:text]
  ensure
    teardown_history
  end

  # ── outside changes ──

  # Changed outside the editor while it was closed: the change is one undo step
  # (it can be undone), and the history before it is kept
  def test_outside_change_on_open
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    File.write(path, "changed elsewhere\n")
    b2 = reopen(path)
    assert_eq "changed elsewhere\n", b2.to_s
    b2.undo
    assert_eq "xabc\n", b2.to_s, "the outside change is undone"
    b2.undo
    assert_eq "abc\n", b2.to_s, "and the history before it is still there"
    b2.redo
    b2.redo # back at the file's text: nothing unsaved
    assert_eq nil, popup_during { open_buf(path).check_history_recovery }, "no prompt"
  ensure
    teardown_history
  end

  # Put back to an earlier saved version (git checkout): the same, an undo step
  def test_file_put_back_to_an_older_save
    setup_history
    path = file("v1\n")
    b = open_buf(path)
    b.add_change(ChangeSet.replace(1, "1", "2"))
    b.save
    File.write(path, "v1\n")
    b2 = reopen(path)
    assert_eq "v1\n", b2.to_s
    b2.undo
    assert_eq "v2\n", b2.to_s
  ensure
    teardown_history
  end

  # Unsaved changes from a crash, and the file changed outside too
  def test_crash_and_outside_change
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "mine "))
    File.write(path, "theirs\n")
    b2 = open_buf(path)
    shown = popup_during { b2.check_history_recovery }
    assert shown && shown["inputs"].key?("discard_btn"), "asked"
    assert shown["title"].include?("changed outside"), shown["title"]
    b2.history_recovery_callback({ "discard_btn" => "submit" }) # keep the file
    assert_eq "theirs\n", b2.to_s
    assert_eq "theirs\n", log_of(path).restore[:text]
    b3 = open_buf(path)
    popup_during { b3.check_history_recovery }
    b3.undo
    assert_eq "mine abc\n", b3.to_s, "the unsaved changes are in the history"
  ensure
    teardown_history
  end

  # Reloading the file while it's open: an outside change and a save point
  def test_reload_while_open
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    File.write(path, "reloaded\n")
    b.revert
    assert_eq "reloaded\n", b.to_s
    r = log_of(path).restore
    assert_eq "reloaded\n", r[:text]
    assert_eq 0, r[:unsaved]
    b2 = reopen(path)
    b2.undo
    assert_eq "xabc\n", b2.to_s
  ensure
    teardown_history
  end

  # Recovered changes, then the older history, all undoable
  def test_undo_through_recovered_changes
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "1"))
    b.save
    b.new_undo_group
    b.add_change(ChangeSet.insert(0, "2")) # unsaved
    b2 = open_buf(path)
    popup_during { b2.check_history_recovery }
    b2.history_recovery_callback({ "yes_btn" => "submit" })
    assert_eq "21abc\n", b2.to_s
    b2.undo
    assert_eq "1abc\n", b2.to_s
    b2.undo
    assert_eq "abc\n", b2.to_s
  ensure
    teardown_history
  end

  # The loaded steps are in disk positions: undoing them with folds closed
  # opens the folds first, and redoing back up closes them again, so steps made
  # after the restart redo on the text they were made on
  def test_undo_after_restart_with_folds
    setup_history
    saved = cnf.fold.start_closed?
    cnf.fold.start_closed = true
    text = "top\n{{{ block\ninside\n}}}\nend\n"
    path = file(text)
    b = open_buf(path)
    b.fold_toggle_at(1)                                   # open
    b.new_undo_group
    i = b.to_s.index("inside")
    b.add_change(ChangeSet.insert(i, "IN "))              # inside the fold's body
    b.new_undo_group
    b.add_change(ChangeSet.insert(b.to_s.size - 1, "!")) # after the fold
    b.save
    full = File.read(path)
    assert_eq "top\n{{{ block\nIN inside\n}}}\nend!\n", full

    b2 = reopen(path)
    assert b2.to_s != full, "the fold is closed after the restart"
    b2.add_change(ChangeSet.insert(0, ">"))              # a step of this session
    b2.new_undo_group
    session = b2.to_s.dup
    b2.undo                                               # the session step
    b2.undo                                               # "!" (loaded): opens the fold
    assert_eq "top\n{{{ block\nIN inside\n}}}\nend\n", b2.content_for_disk
    b2.undo                                               # "IN " (inside the fold)
    assert_eq "top\n{{{ block\ninside\n}}}\nend\n", b2.content_for_disk
    b2.redo
    b2.redo                                               # back at the top: closes the fold
    assert_eq full, b2.content_for_disk
    b2.redo                                               # the session step
    assert_eq session, b2.to_s
    assert_eq ">" + full, b2.content_for_disk
    assert_eq ">" + full, log_of(path).restore[:text]
  ensure
    cnf.fold.start_closed = saved
    teardown_history
  end
  # ── clearing, turning off, renames, deletes, cleanup ──

  def test_clear_history
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    b.history_clear_now
    assert !File.exist?(hist_path(path)), "history file deleted"
    b.undo
    assert_eq "xabc\n", b.to_s, "undo starts from now"
    b.add_change(ChangeSet.insert(0, "y"))
    r = log_of(path).restore
    assert_eq "yxabc\n", r[:text]
    assert_eq 1, r[:undo].size, "a new history, from the cleared point"
  ensure
    teardown_history
  end

  def test_nohistory_file_turns_it_off
    setup_history
    FileUtils.mkdir_p(File.join(@dir, ".vimamsa"))
    File.write(File.join(@dir, ".vimamsa", "nohistory"), "")
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    assert !File.exist?(hist_path(path))
  ensure
    teardown_history
  end

  def test_turn_off_here
    setup_history
    path = file("abc\n")
    other = file("other\n", "other.txt")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    o = open_buf(other)
    o.add_change(ChangeSet.insert(0, "y"))
    b.history_off_here_now
    assert !File.exist?(hist_path(path)) && !File.exist?(hist_path(other)), "the folder's histories are deleted"
    assert File.exist?(File.join(@dir, ".vimamsa", "nohistory"))
    b.add_change(ChangeSet.insert(0, "z"))
    assert !File.exist?(hist_path(path)), "and no new ones"
  ensure
    teardown_history
  end

  def test_rename_moves_the_history
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    new_path = File.join(@dir, "renamed.txt")
    File.rename(path, new_path)
    history_file_renamed(path, new_path)
    assert !File.exist?(hist_path(path))
    assert File.exist?(hist_path(new_path))
    assert_eq nil, HistoryLog.new(hist_path(new_path)).header["path"]
    b2 = reopen(new_path)
    b2.undo
    assert_eq "abc\n", b2.to_s
  ensure
    teardown_history
  end

  def test_rename_in_the_data_dir
    setup_history
    cnf.history.location = "data_dir"
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    old_h = history_file_for(path)
    assert File.exist?(old_h)
    new_path = File.join(@dir, "moved.txt")
    File.rename(path, new_path)
    history_file_renamed(path, new_path)
    assert !File.exist?(old_h)
    assert_eq new_path, HistoryLog.new(history_file_for(new_path)).header["path"]
  ensure
    FileUtils.rm_f(history_file_for(File.join(@dir, "moved.txt"))) if @dir
    teardown_history
  end

  # An encrypted history moves without the key, and still opens with it
  def test_retarget_encrypted
    setup_history
    crypt = Encrypt.new("pw")
    a = File.join(@dir, "a.hist")
    log = HistoryLog.new(a, path: "/x/a", crypt: crypt)
    log.save("secret\n")
    log.append_edit(ChangeSet.insert(0, "top "))
    HistoryLog.new(a).retarget(File.join(@dir, "b.hist"), "/x/b")
    moved = HistoryLog.new(File.join(@dir, "b.hist"), crypt: crypt)
    assert_eq "/x/b", moved.header["path"]
    assert_eq "top secret\n", moved.restore[:text]
  ensure
    teardown_history
  end

  def test_delete_takes_the_history
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    File.delete(path)
    history_file_deleted(path)
    assert !File.exist?(hist_path(path))
    assert !File.exist?(File.join(@dir, ".vimamsa")), "the empty .vimamsa folder too"
  ensure
    teardown_history
  end

  # A folder moved by a file manager: the data dir's histories of its files
  # follow (those beside the files moved with the folder)
  def test_folder_move_in_the_data_dir
    setup_history
    cnf.history.location = "data_dir"
    Dir.mkdir(File.join(@dir, "sub"))
    path = file("abc\n", "sub/n.txt")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    old_h = history_file_for(path)
    assert File.exist?(old_h)
    File.rename(File.join(@dir, "sub"), File.join(@dir, "sub2"))
    history_path_moved(File.join(@dir, "sub"), File.join(@dir, "sub2"))
    new_path = File.join(@dir, "sub2", "n.txt")
    assert !File.exist?(old_h)
    assert_eq File.realpath(new_path), HistoryLog.new(history_file_for(new_path)).header["path"]
    # deleting the folder deletes them
    FileUtils.rm_rf(File.join(@dir, "sub2"))
    history_path_deleted(File.join(@dir, "sub2"), true)
    assert !File.exist?(history_file_for(new_path))
  ensure
    FileUtils.rm_f(history_file_for(File.join(@dir, "sub2", "n.txt"))) if @dir
    teardown_history
  end

  def test_cleanup_of_orphans
    setup_history
    keep = file("keep\n", "keep.txt")
    gone = file("gone\n", "gone.txt")
    [keep, gone].each { |p| open_buf(p).add_change(ChangeSet.insert(0, "x")) }
    File.delete(gone)
    assert_eq 1, history_cleanup(@dir)
    assert File.exist?(hist_path(keep))
    assert !File.exist?(hist_path(gone))
  ensure
    teardown_history
  end
  # ── encrypted files ──

  # Open an encrypted file as Encrypt.open does (without the password dialog)
  def open_encrypted(path, password)
    content = File.read(path)
    crypt = Encrypt.new(password)
    b = Buffer.new(crypt.decrypt_v2(content[11..]))
    b.init_encrypted(crypt: crypt, filename: path, encrypted: content[11..])
    b
  end

  def test_encrypted_file_history
    setup_history
    path = file("secret one\n")
    b = open_buf(path)
    b.set_encrypted("pw")
    b.add_change(ChangeSet.insert(0, "top "))
    assert_eq true, b.save
    assert !File.read(path).include?("secret"), "the file is encrypted"
    b.new_undo_group
    b.add_change(ChangeSet.insert(0, "unsaved "))
    raw = File.binread(hist_path(path))
    assert !raw.include?("secret") && !raw.include?("unsaved") && !raw.include?("top"),
           "no plaintext in the history"
    # after a crash: the unsaved change is offered, with the right password
    b2 = open_encrypted(path, "pw")
    shown = popup_during { b2.check_history_recovery }
    assert shown, "recovery offered"
    assert !shown["inputs"].key?("diff_btn"), "no diff (it would write plaintext to a temp file)"
    b2.history_recovery_callback({ "yes_btn" => "submit" })
    assert_eq "unsaved top secret one\n", b2.to_s
    b2.undo
    b2.undo
    assert_eq "secret one\n", b2.to_s, "undo through the encrypted history"
  ensure
    teardown_history
  end

  # Encrypting a file whose history is plaintext: the history is encrypted
  # too, and keeps its steps
  def test_plaintext_history_encrypted_with_the_file
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.add_change(ChangeSet.insert(0, "plain words "))
    b.save
    assert File.binread(hist_path(path)).include?("plain words"), "plaintext before"
    b.set_encrypted("pw")
    assert !File.binread(hist_path(path)).include?("plain words"), "encrypted after"
    b.save
    b2 = open_encrypted(path, "pw")
    popup_during { b2.check_history_recovery }
    b2.undo
    assert_eq "abc\n", b2.to_s, "the steps from before encrypting are kept"
  ensure
    teardown_history
  end

  def test_new_password_keeps_the_history
    setup_history
    path = file("abc\n")
    b = open_buf(path)
    b.set_encrypted("one")
    b.add_change(ChangeSet.insert(0, "x"))
    b.save
    b.set_encrypted("two")
    b.save
    assert_eq nil, HistoryLog.new(hist_path(path), crypt: Encrypt.new("one")).restore, "the old password doesn't open it"
    b2 = open_encrypted(path, "two")
    popup_during { b2.check_history_recovery }
    b2.undo
    assert_eq "abc\n", b2.to_s
  ensure
    teardown_history
  end
end
