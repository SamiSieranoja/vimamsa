require "tmpdir"

# HistoryLog (lib/vimamsa/history_log.rb): the per-file change log, on its own
# (not yet used by the editor).
class TestHistoryLog < VmaTest
  def with_log(crypt: nil)
    Dir.mktmpdir("vma_history") do |d|
      yield HistoryLog.new(File.join(d, ".vimamsa", "note.txt.hist"), path: File.join(d, "note.txt"), crypt: crypt), d
    end
  end

  def assert_raises(klass)
    yield
    assert(false, "expected #{klass}, nothing was raised")
  rescue klass
    true
  end

  def test_restore_after_save_and_edits
    with_log do |log, _d|
      log.save("hello world\n")
      e1 = ChangeSet.replace(6, "world", "there")
      log.append_edit(e1)
      e2 = ChangeSet.insert(0, "> ")
      log.append_edit(e2)
      r = log.restore
      assert_eq "> hello there\n", r[:text]
      assert_eq "hello world\n", r[:saved]
      assert_eq [e1, e2], r[:undo]
      assert_eq [], r[:redo]
      assert_eq 2, r[:unsaved]
      assert_eq ["note.txt.hist"], Dir.children(File.dirname(log.file)), "one history file per file"
    end
  end

  def test_undo_and_redo_records
    with_log do |log, _d|
      log.save("abc\n")
      a = ChangeSet.insert(3, "D")
      b = ChangeSet.insert(4, "E")
      log.append_edit(a)
      log.append_edit(b)
      log.append_undo
      r = log.restore
      assert_eq "abcD\n", r[:text]
      assert_eq [a], r[:undo]
      assert_eq [b], r[:redo]
      log.append_redo
      assert_eq "abcDE\n", log.restore[:text]
      log.append_undo
      log.append_edit(ChangeSet.insert(0, "X"))
      r = log.restore
      assert_eq "XabcD\n", r[:text]
      assert_eq [], r[:redo], "a new edit after an undo drops the redo stack"
    end
  end

  # Saving keeps the history: undo goes back past any number of saves
  def test_history_kept_over_many_saves
    with_log do |log, _d|
      text = "0\n"
      log.save(text)
      steps = (1..20).map do |n|
        cs = ChangeSet.replace(0, text[0...-1], n.to_s)
        cs.apply!(text)
        log.append_edit(cs)
        log.save(text)
        cs
      end
      r = log.restore
      assert_eq "20\n", r[:text]
      assert_eq 0, r[:unsaved]
      assert_eq steps, r[:undo]
      back = r[:text].dup
      r[:undo].reverse_each { |cs| cs.invert.apply!(back) }
      assert_eq "0\n", back
    end
  end

  def test_cut_and_damaged_blocks
    with_log do |log, _d|
      log.save("abc\n")
      log.append_edit(ChangeSet.insert(0, "1"))
      log.append_edit(ChangeSet.insert(0, "2"))
      full = File.binread(log.file)
      # a crash in the middle of the last append
      File.binwrite(log.file, full[0...-3])
      assert_eq "1abc\n", log.restore[:text]
      # a flipped byte in the last record's payload ends the log there
      bytes = full.dup
      bytes.setbyte(bytes.bytesize - 2, bytes.getbyte(bytes.bytesize - 2) ^ 1)
      File.binwrite(log.file, bytes)
      assert_eq "1abc\n", log.restore[:text]
      assert_eq 2, log.records.size, "the anchor and the first edit"
    end
  end

  # Records added after a crash in the middle of an append are read: the
  # broken block is cut off first, not left in front of them
  def test_append_after_a_cut_block
    with_log do |log, d|
      log.save("abc\n")
      log.append_edit(ChangeSet.insert(0, "1"))
      log.append_edit(ChangeSet.insert(0, "2"))
      File.binwrite(log.file, File.binread(log.file)[0...-3])
      log.append_edit(ChangeSet.insert(0, "3"))
      fresh = HistoryLog.new(log.file, path: File.join(d, "note.txt"))
      assert_eq "31abc\n", fresh.restore[:text]
      # not a history file at all: starts over
      File.binwrite(log.file, "garbage")
      log.append_edit(ChangeSet.insert(0, "x"))
      fresh = HistoryLog.new(log.file, path: File.join(d, "note.txt"))
      assert_eq 1, fresh.records.size
    end
  end

  def test_no_usable_base
    with_log do |log, _d|
      assert_eq nil, log.restore
      log.append_edit(ChangeSet.insert(0, "x")) # records but never saved
      assert_eq nil, log.restore
    end
  end

  # A file put back to an earlier saved version (git checkout, a backup) is
  # recognized as that save, and the text at any point can be rebuilt
  def test_file_back_at_an_older_save
    with_log do |log, d|
      f = File.join(d, "note.txt")
      File.write(f, "v1\n")
      log.save("v1\n", stat: File.stat(f))
      log.append_edit(ChangeSet.replace(1, "1", "2"))
      File.write(f, "v2\n")
      log.save("v2\n", stat: File.stat(f))
      log.append_edit(ChangeSet.replace(1, "2", "3"))
      File.write(f, "v3\n")
      log.save("v3\n", stat: File.stat(f))
      assert_eq :same, log.file_state(f)
      File.utime(Time.now + 5, Time.now + 5, f)
      assert_eq :same, log.file_state(f), "touched, same content"
      File.write(f, "v1\n")
      assert_eq :older, log.file_state(f)
      i = log.anchor_for(f)
      assert_eq 0, i, "the first save"
      assert_eq "v1\n", log.text_at(i)
      assert_eq ["v1\n", "v2\n", "v2\n", "v3\n", "v3\n"], (0...log.records.size).map { |j| log.text_at(j) }
      File.write(f, "something else\n")
      assert_eq :changed, log.file_state(f)
      File.delete(f)
      assert_eq :missing, log.file_state(f)
    end
  end

  def test_location
    Dir.mktmpdir("vma_history") do |d|
      data = File.join(d, "data")
      proj = File.join(d, "proj")
      Dir.mkdir(proj)
      f = File.join(proj, "a.txt")
      File.write(f, "x\n")
      assert_eq File.join(proj, ".vimamsa", "a.txt.hist"), HistoryLog.path_for(f, data_dir: data)
      # a symlink shares its target's history
      link = File.join(d, "link.txt")
      File.symlink(f, link)
      assert_eq HistoryLog.path_for(f, data_dir: data), HistoryLog.path_for(link, data_dir: data)
      # by choice, or when the folder can't be written: the data dir
      in_data = HistoryLog.path_for(f, location: :data_dir, data_dir: data)
      assert in_data.start_with?(File.join(data, "history") + "/"), in_data
      ro = File.join(d, "ro")
      Dir.mkdir(ro)
      g = File.join(ro, "b.txt")
      File.write(g, "y\n")
      File.chmod(0o555, ro)
      begin
        assert HistoryLog.path_for(g, data_dir: data).start_with?(File.join(data, "history") + "/")
      ensure
        File.chmod(0o755, ro)
      end
      # in the data dir the header names the file; beside it, it doesn't
      log = HistoryLog.new(HistoryLog.path_for(f, location: :data_dir, data_dir: data), path: f)
      log.save("x\n")
      assert_eq f, HistoryLog.new(log.file).header["path"]
      beside = HistoryLog.new(HistoryLog.path_for(f, data_dir: data), path: f)
      beside.save("x\n")
      assert HistoryLog.beside?(beside.file), beside.file
      assert_eq nil, HistoryLog.new(beside.file).header["path"]
    end
  end

  def test_incomplete_changeset_refused
    with_log do |log, _d|
      assert_raises(ArgumentError) { log.append_edit(ChangeSet.delete(0, 2)) }
    end
  end

  def test_encrypted
    crypt = Encrypt.new("secret pass")
    with_log(crypt: crypt) do |log, _d|
      log.save("password=hunter2\n")
      log.append_edit(ChangeSet.replace(9, "hunter2", "xyzzy99"))
      raw = File.binread(log.file)
      assert !raw.include?("hunter2") && !raw.include?("xyzzy99") && !raw.include?("password"),
             "no plaintext in the history file"
      r = log.restore
      assert_eq "password=xyzzy99\n", r[:text]
      # another key, or none, can't read it
      assert_eq nil, HistoryLog.new(log.file, crypt: Encrypt.new("wrong")).restore
      assert_eq nil, HistoryLog.new(log.file).restore
      # the key is derived once per salt, not per block
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      20.times { |i| log.append_edit(ChangeSet.insert(0, i.to_s)) }
      log.restore
      assert Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0 < 2, "per-block key derivation?"
    end
  end

  # A plaintext history of a file that has since been encrypted is replaced,
  # not extended, so no plaintext stays next to the encrypted file
  def test_plaintext_history_replaced_when_encrypted
    with_log do |log, d|
      log.save("plain secret\n")
      enc = HistoryLog.new(log.file, path: File.join(d, "note.txt"), crypt: Encrypt.new("k"))
      assert !enc.readable?
      enc.save("plain secret\n")
      assert !File.binread(log.file).include?("plain secret")
      assert_eq "plain secret\n", enc.restore[:text]
    end
  end

  # Over the size limit, a save keeps the newest undo steps, the redo stack and
  # the saves the kept steps pass through
  def test_size_limit
    with_log do |log, d|
      f = File.join(d, "note.txt")
      text = "start\n"
      log.save(text)
      steps = []
      200.times do |n|
        cs = ChangeSet.insert(0, "line #{n} " + "x" * 40 + "\n")
        cs.apply!(text)
        log.append_edit(cs)
        steps << cs
        if n == 190
          File.write(f, text)
          log.save(text) # an earlier save inside the kept range
          @saved_190 = text.dup
        end
      end
      # two undone steps form the redo stack
      2.times { log.append_undo; steps.pop.invert.apply!(text) }
      log.save(text, max_kb: 4)
      assert File.size(log.file) < 4 * 1024 + 2000, "size #{File.size(log.file)}"
      r = log.restore
      assert_eq text, r[:text]
      assert_eq 0, r[:unsaved]
      assert r[:undo].size > 10 && r[:undo].size < 198, "kept #{r[:undo].size} steps"
      assert_eq steps.last(r[:undo].size), r[:undo], "the newest steps are kept"
      assert_eq 2, r[:redo].size
      redone = text.dup
      r[:redo].reverse_each { |cs| cs.apply!(redone) }
      assert redone.start_with?("line 199 "), "redo gives back the undone steps"
      File.write(f, @saved_190)
      assert_eq :older, log.file_state(f), "the earlier save is still found"
      assert_eq @saved_190, log.text_at(log.anchor_for(f))
      # under the limit nothing is dropped
      log.save(text, max_kb: 1000)
      assert_eq r[:undo].size, log.restore[:undo].size
    end
  end

  # Random edits, undos, redos and saves (some with a small size limit),
  # compared with an in-memory model of the editor's undo
  def test_random_sessions
    rng = Random.new(9)
    alpha = ["a", "b", "ä", "€", "\n", "xy"]
    40.times do |round|
      crypt = round % 4 == 0 ? Encrypt.new("pw#{round}") : nil
      with_log(crypt: crypt) do |log, _d|
        text = "start\n"
        undos = []
        redos = []
        log.save(text)
        saved = text.dup
        limited = false
        rng.rand(5..40).times do
          case rng.rand(10)
          when 0..5
            pos = text.empty? ? 0 : rng.rand(0..text.size - 1)
            cs = if rng.rand < 0.5 || text.size < 3
                   ChangeSet.insert(pos, Array.new(rng.rand(1..3)) { alpha.sample(random: rng) }.join)
                 else
                   n = rng.rand(1..[text.size - 1 - pos, 3].max)
                   ChangeSet.delete(pos, text[pos, n])
                 end
            next if cs.empty? || cs.old_len > text.size
            cs.apply!(text)
            undos << cs
            redos = []
            log.append_edit(cs)
          when 6, 7
            next if undos.empty?
            cs = undos.pop
            cs.invert.apply!(text)
            redos << cs
            log.append_undo
          when 8
            next if redos.empty?
            cs = redos.pop
            cs.apply!(text)
            undos << cs
            log.append_redo
          else
            limit = rng.rand < 0.3 ? 1 : nil
            log.save(text, max_kb: limit)
            limited ||= !limit.nil?
            saved = text.dup
          end
        end
        r = log.restore
        ctx = "round #{round} text=#{text.inspect}"
        assert_eq text, r[:text], ctx
        assert_eq saved, r[:saved], ctx
        assert_eq redos, r[:redo], ctx
        if limited
          assert_eq undos.last(r[:undo].size), r[:undo], ctx
        else
          assert_eq undos, r[:undo], ctx
        end
      end
    end
  end
  # A history moved next to its file drops the path (and an old one that has
  # a path loses it at the next save); one moved to the data dir gets it.
  def test_header_path_only_in_the_data_dir
    Dir.mktmpdir("vma-hist-") do |d|
      hdir = File.join(d, ".vimamsa")
      other = File.join(d, "data", "history")
      old = HistoryLog.new(File.join(other, "x.hist"), path: "/old/a.txt")
      old.save("a\n")
      assert_eq "/old/a.txt", old.header["path"]
      HistoryLog.new(old.file).retarget(File.join(hdir, "a.txt.hist"), "/new/a.txt")
      assert_eq nil, HistoryLog.new(File.join(hdir, "a.txt.hist")).header["path"]
      HistoryLog.new(File.join(hdir, "a.txt.hist")).retarget(File.join(other, "y.hist"), "/new/a.txt")
      assert_eq "/new/a.txt", HistoryLog.new(File.join(other, "y.hist")).header["path"]

      # a history written before this, beside the file with a path in it
      legacy = File.join(hdir, "b.txt.hist")
      l = HistoryLog.new(File.join(other, "z.hist"), path: "/old/b.txt")
      l.save("b\n")
      FileUtils.mkdir_p(hdir)
      FileUtils.mv(l.file, legacy)
      assert_eq "/old/b.txt", HistoryLog.new(legacy).header["path"]
      HistoryLog.new(legacy).save("b2\n")
      assert_eq nil, HistoryLog.new(legacy).header["path"]
      assert_eq "b2\n", HistoryLog.new(legacy).restore[:text]
    end
  end
end
