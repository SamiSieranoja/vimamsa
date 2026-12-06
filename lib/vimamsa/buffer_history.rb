require "tempfile"

module Vimamsa

# The buffer's side of its file's change log (HistoryLog): every change is
# logged as it's applied, saves add an anchor, undo and redo are logged too,
# and a file opened with unsaved changes in its history (the editor didn't stop
# normally) offers to load them.
#
# The log follows the text as saved on disk (closed folds expanded). It must
# always know the text the buffer has: "attached" means it does. The first
# change after the file is opened attaches it (history_attach): when the log
# and the buffer disagree then (no history yet, or the file was changed some
# other way), the difference is logged as an outside change. Anything that
# changes the text without the log (set_content, undoing a step from before
# the log was attached) detaches it, so the next change checks again.
#
# Each change is logged at once, so a crash loses nothing. The first change of
# an undo group starts a step in the log, the rest join it ("j"), so the log's
# undo steps are the editor's. A group whose changes cancel out is dropped by
# the editor, and by the log ("drop").
class Buffer
  # The HistoryLog of this buffer's file, or nil: no file, history off, a
  # read-only page. An encrypted file's history is encrypted with its key.
  def history
    return nil unless history_enabled?
    path = File.expand_path(@fname)
    if @history_path != path || !@history_crypt.equal?(@crypt)
      @history_path = path
      @history_crypt = @crypt
      @history_attached = false
      @history = history_opted_out?(path) ? nil : HistoryLog.new(history_file_for(path), path: path, crypt: @crypt)
    end
    @history
  end

  def history_enabled?
    !@fname.nil? && cnf.history.enabled? != false && !@read_only && !@history_failed
  end

  # The file's text as saved on disk, decrypted for an encrypted file; nil if
  # there's no file or it can't be read
  def history_disk_text
    return nil unless @fname && File.file?(@fname)
    if @crypt && Encrypt.is_encrypted?(@fname)
      content = read_file("", @fname)
      header = content[0..10]
      payload = content[11..]
      header == Encrypt::HEADER_V1 ? @crypt.decrypt_v1(payload) : @crypt.decrypt_v2(payload)
    else
      read_file_with_format(@fname)[0]
    end
  rescue StandardError
    nil
  end

  # The buffer was just set to be encrypted, or got a new password
  # (Buffer#set_encrypted; old_crypt: its key before, nil if none): its history
  # is written again with the new key, keeping the undo history, so no
  # plaintext stays next to the file. One that can't be read is deleted.
  def history_encryption_set(old_crypt = nil)
    return if @fname.nil?
    history_files_of(@fname).each do |f|
      next unless File.exist?(f)
      old = HistoryLog.new(f, path: File.expand_path(@fname), crypt: old_crypt)
      old.rewrite_with(@crypt) || File.delete(f)
    end
    @history_path = nil
  rescue SystemCallError => ex
    message("Could not encrypt the edit history: #{ex.message}")
  end

  # Diffs are written to temp files: not for an encrypted buffer's text
  def history_diff_allowed?
    @crypt.nil?
  end

  def history_max_kb
    kb = cnf.history.max_kb!
    kb.nil? || kb.to_i <= 0 ? nil : kb.to_i
  end

  # The file's history file may have moved (history_file_renamed): look it up
  # again on the next change
  def history_detach_path
    @history_path = nil
    @history_attached = false
  end

  # The text changed without the log (set_content, an undo of a step the log
  # doesn't have): the next change checks the log against the buffer again
  def history_detach
    @history_attached = false
  end

  # Before a change: attach the log if needed. Returns nil when nothing is to be
  # logged, true when the buffer is the text on disk, or the disk text before
  # the change (closed folds) to diff against afterwards.
  def history_before_change
    return nil if @history_suppress
    h = history
    return nil if h.nil?
    history_attach unless @history_attached
    return nil unless @history_attached
    return :fold if @history_fold_op
    @folds.nil? || @folds.empty? ? true : content_for_disk
  end

  # A fold opened or closed: the buffer text changes, the text on disk doesn't
  def history_fold_change
    @history_fold_op = true
    yield
  ensure
    @history_fold_op = false
  end

  # After a change cs: log it. new_step: it starts an undo step.
  def history_after_change(cs, new_step, before)
    return if before.nil? || !@history_attached
    disk_cs = case before
              when true then cs
              when :fold then ChangeSet.new # an undo step of its own that changes nothing on disk
              else diff_changeset(content_for_disk, before)
              end
    return if disk_cs.empty? && !new_step # a fold opened or closed inside a step
    history_write { |h| h.append_edit(disk_cs, kind: @reloading ? :external : :edit, join: !new_step) }
    @history_step_logged = true
  end

  # The editor dropped the undo group being built (its changes cancelled out)
  def history_group_dropped
    if @history_step_logged && @history_attached
      history_write { |h| h.append_drop }
    end
    @history_step_logged = false
  end

  def history_group_closed
    @history_step_logged = false
  end

  # The undo step at index i of the edit history was undone. Steps from before
  # the log was attached aren't in it: then it detaches.
  def history_undone(i)
    return unless @history_attached
    return history_detach if i < @history_floor.to_i
    history_write { |h| h.append_undo }
  end

  # A step was redone. logged: it was undone while the log was attached (the
  # redo entries below @history_redo_unlogged weren't).
  def history_redone(logged)
    return unless @history_attached
    return history_detach unless logged
    history_write { |h| h.append_redo }
  end

  # Before a redo: is the entry on top of the redo stack one the log has?
  def history_redo_logged?
    n = @history_redo_unlogged.to_i
    return true if @redo_stack.size > n
    @history_redo_unlogged = n - 1 if n > 0
    false
  end

  # The file was saved: a new anchor and base copy
  def history_saved
    h = history
    return if h.nil? || (!h.exist? && !@history_attached)
    history_attach unless @history_attached
    return unless @history_attached
    text = content_for_disk
    history_write { |hh| hh.save(text, stat: (File.stat(@fname) rescue nil), max_kb: history_max_kb) }
  end

  # Make the log's text the buffer's. The changes made so far become steps
  # below @history_floor (the log doesn't have them).
  def history_attach
    h = history
    return if h.nil?
    disk = content_for_disk
    r = h.exist? && h.readable? ? h.restore : nil
    history_write do |hh|
      if r.nil?
        saved = history_disk_text
        saved = nil unless saved.is_a?(String)
        hh.save(saved || "", stat: saved ? File.stat(@fname) : nil, max_kb: history_max_kb)
        base = saved || ""
        hh.append_edit(diff_changeset(disk, base), kind: :external) if base != disk
      elsif r[:text] != disk
        hh.append_edit(diff_changeset(disk, r[:text]), kind: :external)
      end
    end
    return if @history_failed
    new_undo_group
    @history_floor = @edit_history.size
    @history_redo_unlogged = @redo_stack.size
    @history_attached = true
    history_git_exclude
  end

  # A write to the history file. On an error the history is turned off for
  # this buffer, with a message, so editing goes on.
  def history_write
    yield @history
  rescue SystemCallError, IOError => ex
    @history_failed = true
    @history_attached = false
    message("Edit history of #{File.basename(@fname)} turned off: #{ex.message}")
  end

  # In a git work tree, keep the history directory out of git status:
  # `.vimamsa/` in .git/info/exclude (not committed), once per repository
  def history_git_exclude
    hist = @history&.file
    return unless hist && File.basename(File.dirname(hist)) == ".vimamsa"
    dir = File.dirname(File.dirname(hist))
    gitdir = nil
    d = dir
    loop do
      g = File.join(d, ".git")
      if File.directory?(g)
        gitdir = g
      elsif File.file?(g) && File.read(g) =~ /\Agitdir: (.+)$/
        gitdir = File.expand_path($1.strip, d)
      end
      break if gitdir || d == File.dirname(d)
      d = File.dirname(d)
    end
    return if gitdir.nil?
    $history_git_excluded ||= {}
    return if $history_git_excluded[gitdir]
    $history_git_excluded[gitdir] = true
    ex = File.join(gitdir, "info", "exclude")
    lines = File.exist?(ex) ? File.read(ex).lines.map(&:strip) : []
    return if lines.include?(".vimamsa/") || lines.include?(".vimamsa")
    FileUtils.mkdir_p(File.dirname(ex))
    File.open(ex, "a") { |io| io.write("\n") if File.size?(ex) && !File.read(ex).end_with?("\n"); io.puts(".vimamsa/") }
  rescue SystemCallError, IOError
    nil
  end

  # ── clearing and turning off ──

  # Delete this file's edit history (deleted text stays in the history, and a
  # history next to the file goes along when the folder is copied). Undo then
  # starts from now.
  def history_clear
    return message("No edit history: the buffer has no file") if @fname.nil?
    Gui.confirm("Clear the edit history of <b>#{CGI.escapeHTML(File.basename(@fname))}</b>? Undo won't go back further than now.",
                proc { |x| history_clear_now if x["yes_btn"] == "submit" })
  end

  def history_clear_now
    history_file_deleted(@fname)
    @edit_history = []
    @redo_stack = []
    @current_group = []
    @history_disk_steps = nil
    @history_expanded = nil
    @history_path = nil # look up the history (and the opt-out) again
    @history_attached = false
    message("Cleared the edit history of #{File.basename(@fname)}")
  end

  # Turn off edit history for every file in this file's folder: a
  # `.vimamsa/nohistory` file there. The folder's existing histories are deleted.
  def history_off_here
    return message("No edit history: the buffer has no file") if @fname.nil?
    dir = File.dirname(File.expand_path(@fname))
    Gui.confirm("Turn off the edit history of the files in <b>#{CGI.escapeHTML(dir)}</b>? Their history files there are deleted.",
                proc { |x| history_off_here_now if x["yes_btn"] == "submit" })
  end

  def history_off_here_now
    dir = File.dirname(File.expand_path(@fname))
    hdir = File.join(dir, ".vimamsa")
    FileUtils.mkdir_p(hdir)
    Dir.glob(File.join(hdir, "*.hist")).each { |f| File.delete(f) }
    File.write(File.join(hdir, "nohistory"), "Vimamsa keeps no edit history of the files in this folder.\n")
    history_clear_now
    message("Edit history turned off for #{dir}")
  rescue SystemCallError => ex
    message("Could not turn off the edit history: #{ex.message}")
  end

  # ── undo and redo after a restart ──

  # Load the undo and redo stacks of the file's history into the buffer, when
  # the history ends with the buffer's text (the file as last saved) and the
  # buffer has no steps of its own yet. The steps are in disk positions
  # (@history_disk_steps): with closed folds, undo opens the folds first
  # (history_undo_prepare). Returns true when something was loaded.
  def history_load_undo(r = nil)
    h = history
    return false if h.nil? || !h.exist? || !h.readable?
    return false unless @edit_history.empty? && @current_group.empty? && @redo_stack.empty?
    r ||= h.restore
    return false if r.nil? || r[:text] != content_for_disk
    @edit_history = r[:undo].dup
    @redo_stack = r[:redo].dup
    @history_disk_steps = {}.compare_by_identity
    (@edit_history + @redo_stack).each { |cs| @history_disk_steps[cs] = true }
    @history_disk_count = @edit_history.size # the loaded steps are the bottom ones
    @history_floor = 0
    @history_redo_unlogged = 0
    @history_attached = true
    @history_expanded = nil
    history_git_exclude
    @edit_history.any? || @redo_stack.any?
  end

  def history_disk_step?(cs)
    !@history_disk_steps.nil? && @history_disk_steps.key?(cs)
  end

  # Before undoing cs: a loaded step is in disk positions, so with closed folds
  # they're opened first (quietly: the text on disk doesn't change). Redoing
  # back up to the loaded steps' top closes them again (history_redo_done).
  def history_undo_prepare(cs)
    return unless history_disk_step?(cs)
    _fold_state
    return if @folds.empty?
    @history_expanded = fold_expand_all_quietly
  end

  # After redoing cs: back at the top of the loaded steps, the folds opened for
  # undoing them close again, so the session's own steps redo on the text they
  # were made on
  def history_redo_done(cs)
    return unless history_disk_step?(cs) && @history_expanded
    return unless @edit_history.size == @history_disk_count.to_i
    fold_collapse_again(@history_expanded)
    @history_expanded = nil
  end

  # A new change below the top of the loaded steps (after undoing into them):
  # the redo stack is gone, and the folds stay open
  def history_change_made
    @history_expanded = nil
    @history_disk_count = [@history_disk_count.to_i, @edit_history.size].min if @history_disk_steps
  end

  # ── crash recovery ──

  # When the file is opened: unsaved changes in its history, with the file as
  # it was saved, mean the editor didn't stop normally. Offer to load them.
  # Otherwise load the undo history (history_load_undo).
  def check_history_recovery
    h = history
    return if h.nil? || !h.exist? || !h.readable?
    r = h.restore
    return if r.nil?
    disk = content_for_disk
    return history_load_undo(r) if r[:text] == disk
    if r[:unsaved] == 0
      # The history ended at a save, and the file is different: changed outside
      # the editor (or put back to an older version)
      return history_outside_change(r, disk)
    end
    changed = h.file_state(@fname, content: disk) != :same
    @history_recovery = r
    name = "<b>#{CGI.escapeHTML(File.basename(@fname))}</b>"
    inputs = if changed
               { "discard_btn" => { :label => "Keep the file", :type => :button, :default_focus => true },
                 "yes_btn" => { :label => "Load my changes", :type => :button },
                 "diff_btn" => { :label => "Review diff", :type => :button } }
             else
               { "yes_btn" => { :label => "Load", :type => :button, :default_focus => true },
                 "diff_btn" => { :label => "Review diff", :type => :button },
                 "discard_btn" => { :label => "Discard", :type => :button } }
             end
    inputs.delete("diff_btn") unless history_diff_allowed?
    title = if changed
              "Unsaved changes to #{name} were found in its edit history (the editor didn't stop normally), and the file was changed outside the editor since. Keep the file as it is (your changes stay in the undo history), or load your changes over it?"
            else
              "Unsaved changes to #{name} were found in its edit history: the editor didn't stop normally. Load them?"
            end
    PopupFormGenerator.new({ "title" => title, "inputs" => inputs,
                             :callback => proc { |x| history_recovery_callback(x) } }).run
  end

  # The file differs from its last save in the history: log the way from that
  # save to the file as one outside change (an undo step, so it can be undone),
  # with the file as the new save point, then load the undo history
  def history_outside_change(r, disk)
    older = history.anchor_for(@fname, content: disk)
    history_write do |h|
      h.append_edit(diff_changeset(disk, r[:text]), kind: :external)
      h.save(disk, stat: (File.stat(@fname) rescue nil), max_kb: history_max_kb)
    end
    return if @history_failed
    @history_attached = false
    history_load_undo
    what = older ? "was put back to an earlier saved version" : "was changed outside the editor"
    message("#{File.basename(@fname)} #{what}; undo goes back to the last version saved here")
  end

  def history_recovery_callback(x)
    r = @history_recovery
    return if r.nil?
    if x["yes_btn"] == "submit"
      history_load_recovered(r)
    elsif x["diff_btn"] == "submit"
      tmp = Tempfile.new(["vma_recovered", File.extname(@fname)])
      tmp.write(r[:text])
      tmp.close
      diff_str = run_cmd("diff -u #{Shellwords.escape(@fname)} #{Shellwords.escape(tmp.path)}")
      tmp.unlink
      create_new_file(nil, diff_str.empty? ? "(no differences)\n" : diff_str)
      vma.buf.set_language("diff") unless diff_str.empty?
      check_history_recovery
    elsif x["discard_btn"] == "submit"
      history_discard_recovered(r)
    end
  end

  # Put the recovered text into the buffer. The log already ends with it, so
  # this isn't logged; the buffer is then modified (unsaved), as before the crash.
  def history_load_recovered(r)
    @history_recovery = nil
    @history_suppress = true
    begin
      _fold_state
      if !@folds.empty? || (cnf.fold.start_closed? && r[:text] =~ FOLD_START_RE)
        revert_by_replace(r[:text].dup) # folded text isn't in the buffer: a diff wouldn't line up
      else
        revert_by_diff(r[:text])
      end
    ensure
      @history_suppress = false
    end
    # The undo history is the history's, which ends with the loaded text (the
    # reload step itself isn't one)
    @edit_history = []
    @current_group = []
    @redo_stack = []
    history_load_undo(r)
    @t_modified = Time.now
    refresh_title
    message("Loaded the unsaved changes of #{File.basename(@fname)}")
  end

  # Keep the file as it is. The unsaved changes stay in the history as steps,
  # followed by an outside change back to the file's text, so they can still be
  # got back with undo.
  def history_discard_recovered(r)
    @history_recovery = nil
    disk = content_for_disk
    history_write do |h|
      h.append_edit(diff_changeset(disk, r[:text]), kind: :external)
      h.save(disk, stat: (File.stat(@fname) rescue nil), max_kb: history_max_kb)
    end
    @history_attached = false
    history_load_undo
    message("Discarded the unsaved changes of #{File.basename(@fname)} (still in its edit history)")
  end
end

# ── history files, for any code that renames, moves or deletes files ──

def history_location
  (cnf.history.location! || "beside").to_s == "data_dir" ? :data_dir : :beside
end

# The history file of path, where the settings put it
def history_file_for(path)
  HistoryLog.path_for(path, location: history_location, data_dir: vma_data_dir)
end

# Where a history of path can be: next to it and in the data dir
def history_files_of(path)
  [HistoryLog.path_for(path, location: :beside, data_dir: vma_data_dir),
   HistoryLog.path_for(path, location: :data_dir, data_dir: vma_data_dir)].uniq
end

# A `.vimamsa/nohistory` file in path's folder turns its history off
def history_opted_out?(path)
  File.exist?(File.join(File.dirname(File.expand_path(path)), ".vimamsa", "nohistory"))
end

# path was renamed or moved to new_path: its history goes along (the file
# managers call this after moving a file)
def history_file_renamed(path, new_path)
  history_files_of(path).each do |f|
    next unless File.exist?(f)
    target = HistoryLog.beside?(f) ? HistoryLog.path_for(new_path, location: :beside, data_dir: vma_data_dir) :
                                                          HistoryLog.path_for(new_path, location: :data_dir, data_dir: vma_data_dir)
    HistoryLog.new(f).retarget(target, File.expand_path(new_path))
  end
  vma.buffers.list.each { |b| b.history_detach_path if b.is_a?(Buffer) }
rescue SystemCallError => ex
  message("Could not move the edit history of #{File.basename(path)}: #{ex.message}")
end

# path was deleted: so is its history
def history_file_deleted(path)
  history_files_of(path).each { |f| File.delete(f) if File.exist?(f) }
  dir = File.join(File.dirname(File.expand_path(path)), ".vimamsa")
  Dir.rmdir(dir) if File.directory?(dir) && Dir.empty?(dir)
rescue SystemCallError => ex
  message("Could not delete the edit history of #{File.basename(path)}: #{ex.message}")
end

# The data dir's histories of files under dir: [history file, its file's path]
def history_data_dir_entries_under(dir)
  pre = File.expand_path(dir).chomp("/") + "/"
  Dir.glob(File.join(vma_data_dir, "history", "*.hist")).filter_map do |f|
    path = (HistoryLog.new(f).header["path"] rescue nil)
    [f, path] if path&.start_with?(pre)
  end
end

# A file manager moved or renamed path (a file or a folder) to new_path: the
# histories go along. Those beside the files of a folder (its `.vimamsa/`)
# moved with it; the data dir's are moved here.
def history_path_moved(path, new_path)
  if File.directory?(new_path) && !File.symlink?(new_path)
    old_pre = File.expand_path(path).chomp("/") + "/"
    history_data_dir_entries_under(path).each do |f, p|
      np = File.join(File.expand_path(new_path), p[old_pre.size..])
      HistoryLog.new(f).retarget(HistoryLog.path_for(np, location: :data_dir, data_dir: vma_data_dir), np)
    end
    vma.buffers.list.each { |b| b.history_detach_path if b.is_a?(Buffer) }
  else
    history_file_renamed(path, new_path)
  end
rescue SystemCallError => ex
  message("Could not move the edit history of #{File.basename(path)}: #{ex.message}")
end

# A file manager deleted path (a file or a folder): its histories go too.
# was_dir: whether path was a folder (it no longer exists to check).
def history_path_deleted(path, was_dir)
  if was_dir
    history_data_dir_entries_under(path).each { |f, _p| File.delete(f) if File.exist?(f) }
  else
    history_file_deleted(path)
  end
rescue SystemCallError => ex
  message("Could not delete the edit history of #{File.basename(path)}: #{ex.message}")
end

# Delete the histories whose file no longer exists: in folder's `.vimamsa/`
# and in the data dir. Returns how many.
def history_cleanup(folder)
  n = 0
  hdir = File.join(folder, ".vimamsa")
  Dir.glob(File.join(hdir, "*.hist")).each do |f|
    next if File.exist?(File.join(folder, File.basename(f, ".hist")))
    File.delete(f)
    n += 1
  end
  Dir.rmdir(hdir) if File.directory?(hdir) && Dir.empty?(hdir)
  Dir.glob(File.join(vma_data_dir, "history", "*.hist")).each do |f|
    path = HistoryLog.new(f).header["path"]
    next if path.nil? || File.exist?(path)
    File.delete(f)
    n += 1
  end
  n
end

end # module Vimamsa
