require "digest"
require "json"
require "zlib"
require "fileutils"
require "securerandom"

module Vimamsa

  # The change log of one file, in one history file: the text at the last save
  # (the base copy) and the changes, so undo and redo survive a restart and
  # unsaved edits survive a crash.
  #
  # Where it's kept (path_for): next to the file, in a hidden directory of its
  # folder, `<folder>/.vimamsa/<name>.hist`, so it's copied along with the
  # folder to another computer. When that folder can't be written (or with
  # location :data_dir), in `<data dir>/history/<sha256 of the path>.hist`.
  #
  # The file: MAGIC, then blocks [length: u32][crc32: u32][type: u8][payload],
  # the CRC over the type and payload:
  #   header  JSON {"v":1, "path":…, "salt":…}; never encrypted. "path" only
  #           in the data dir, where the name is a hash and can't tell which
  #           file it is; beside the file, the name says it, and an absolute
  #           path would go stale (and give the folder's old location away)
  #           when the folder is moved or copied.
  #   base    the text at the last save, zlib-compressed
  #   record  JSON; its "k" is the kind:
  #     edit      a new undo step (its changeset in "cs"); clears the redo stack.
  #               With "j", it joins the last step instead (the editor logs each
  #               change at once and composes an undo step from several).
  #     drop      the last step went away (its changes cancelled out)
  #     undo      the last undo step was undone
  #     redo      the last undone step was done again
  #     external  a change made outside the editor, as an undo step (like edit)
  #     anchor    the text was saved: its SHA-256, length and line count, and
  #               the file's mtime, size and inode
  #
  # Records are appended between saves. A save rewrites the file (temp file and
  # rename): the header, the new base copy, the records and a new anchor. That
  # is also where the size limit applies (max_kb): over it, the history is
  # rewritten in a short form that keeps the newest undo steps (compact).
  #
  # Saving never clears the history: undo goes back past any number of saves.
  # The base copy is only where replaying starts; any point of the history can
  # be rebuilt from it, forward or backward (text_at).
  #
  # An encrypted file's history is encrypted with its key (crypt: its Encrypt):
  # the base copy and each record with AES-256-GCM, under a salt kept in the
  # header, so the key is derived once.
  #
  # Reading stops at the first block that is cut short, has a wrong CRC or
  # can't be decrypted: the normal result of a crash in the middle of an append.
  class HistoryLog
    VERSION = 1
    MAGIC = "VMAHIST\x01".b
    HEADER = 9 # bytes before a block's payload: length, crc32, type
    T_HEADER = 0
    T_BASE = 1
    T_RECORD = 2
    NONCE_LEN = 12
    TAG_LEN = 16

    attr_reader :file

    # The history file for path. location: :beside (next to the file, falling
    # back to the data dir when its folder isn't writable) or :data_dir.
    def self.path_for(path, location: :beside, data_dir:)
      real = File.exist?(path) ? File.realpath(path) : File.expand_path(path)
      if location == :beside
        dir = File.join(File.dirname(real), ".vimamsa")
        ok = File.directory?(dir) ? File.writable?(dir) : File.writable?(File.dirname(real))
        return File.join(dir, "#{File.basename(real)}.hist") if ok
      end
      File.join(data_dir, "history", "#{Digest::SHA256.hexdigest(real)}.hist")
    end

    # Whether the history file is kept next to its file (in `.vimamsa/`)
    def self.beside?(file)
      File.basename(File.dirname(file)) == ".vimamsa"
    end

    # file: the history file. path: the file it's the history of (kept in the
    # header of a history in the data dir). crypt: the Encrypt of an encrypted
    # buffer.
    def initialize(file, path: nil, crypt: nil)
      @file = file
      @path = path
      @crypt = crypt
    end

    def exist?
      File.exist?(@file)
    end

    # The header of the history file ({} if there's none)
    def header
      read[:header]
    end

    # Whether the history can be read with the key given (none for a plaintext
    # history, one for an encrypted one)
    def readable?
      h = header
      return true if h.empty?
      h["salt"] ? !@crypt.nil? : @crypt.nil?
    end

    # One undo step (or an outside change, kind :external). join: the change
    # belongs to the last step (composed into it).
    def append_edit(changeset, kind: :edit, join: false, time: Time.now, cursor: nil)
      raise ArgumentError, "a logged change needs its deleted text" unless changeset.complete?
      h = { "k" => kind.to_s, "cs" => changeset.to_a, "t" => time.to_f, "c" => cursor }
      h["j"] = true if join
      append(h)
    end

    # The last undo step is gone (its changes cancelled each other out)
    def append_drop(time: Time.now)
      append({ "k" => "drop", "t" => time.to_f })
    end

    def append_undo(time: Time.now)
      append({ "k" => "undo", "t" => time.to_f })
    end

    def append_redo(time: Time.now)
      append({ "k" => "redo", "t" => time.to_f })
    end

    # Write the whole history again with crypt (an Encrypt, or nil for none):
    # a file's history after the file was set to be encrypted. Read with the
    # current key, so the undo history is kept. false if it can't be read.
    def rewrite_with(crypt)
      return false unless exist? && readable?
      parsed = read
      base = parsed[:base]
      recs = parsed[:records].dup
      @crypt = crypt
      @cache = nil
      write_all(base, recs)
      true
    end

    # Move the history to new_file, as the history of path (the file was renamed
    # or moved). Only the header (never encrypted) is rewritten; the other blocks
    # are copied as they are, so no key is needed.
    def retarget(new_file, path)
      data = File.binread(@file)
      return false unless data.start_with?(MAGIC)
      pos = MAGIC.bytesize
      len, _crc, type = data.byteslice(pos, HEADER).unpack("L<L<C")
      return false unless type == T_HEADER && len
      hdr = (JSON.parse(data.byteslice(pos + HEADER, len).force_encoding(Encoding::UTF_8)) rescue {})
      if self.class.beside?(new_file)
        hdr.delete("path")
      else
        hdr["path"] = path
      end
      rest = data.byteslice((pos + HEADER + len)..)
      FileUtils.mkdir_p(File.dirname(new_file))
      tmp = "#{new_file}.tmp#{Process.pid}"
      File.open(tmp, "wb") { |io| io.write(MAGIC + block(T_HEADER, JSON.generate(hdr), key: nil) + rest); io.fsync }
      File.rename(tmp, new_file)
      File.delete(@file) if File.exist?(@file) && File.expand_path(@file) != File.expand_path(new_file)
      @file = new_file
      @path = path
      @cache = nil
      true
    ensure
      File.delete(tmp) if tmp && File.exist?(tmp)
    end

    # The text was saved: rewrite the history file with text as the base copy
    # and a new anchor. stat: the saved file's File::Stat (for the cheap check in
    # file_state). max_kb: the limit for the records (nil: none).
    def save(text, stat: nil, max_kb: nil, time: Time.now)
      recs = readable? ? records : []
      a = { k: :anchor, t: time.to_f, sha: Digest::SHA256.hexdigest(text),
            len: text.size, lines: text.count("\n") }
      a.merge!(mtime: stat.mtime.to_f, size: stat.size, ino: stat.ino) if stat
      recs += [a]
      recs = compact(recs, text, max_kb * 1024) if max_kb && records_size(recs) > max_kb * 1024
      write_all(text, recs)
    end

    # The records, oldest first, as Hashes with symbol keys and the changeset
    # parsed (:cs). Stops at the first damaged block.
    def records
      read[:records]
    end

    # The last anchor record, or nil
    def anchor(recs = records)
      recs.reverse_each { |r| return r if r[:k] == :anchor }
      nil
    end

    # The base copy's text, or nil if there's none or it's damaged
    def base_text
      read[:base]
    end

    # Rebuild the state from the base copy and the records:
    #   text:    the text after the last record
    #   saved:   the text at the last anchor (what should be on disk)
    #   undo:    the undo stack, oldest first (ChangeSets, each made after the one
    #            before it; undo inverts the last). It goes back to the first
    #            record, past any number of saves.
    #   redo:    the redo stack, the next step to redo last
    #   unsaved: the number of records after the last anchor (> 0: unsaved changes)
    # nil when there's no usable base copy (missing, damaged, named by no anchor,
    # or encrypted with another key).
    def restore
      recs = records
      r = replay(recs)
      return nil if r.nil?
      undos, redos = stacks(recs)
      last = recs.rindex { |x| x[:k] == :anchor }
      { text: r.call(recs.size - 1), saved: r.call(last),
        undo: undos, redo: redos, unsaved: recs.size - 1 - last }
    rescue ArgumentError
      # a changeset that doesn't fit the text: the base and the log disagree
      nil
    end

    # The text right after record i (an index into records), at any point of the
    # history. nil when there's no usable base copy.
    def text_at(i)
      r = replay(records)
      r && r.call(i)
    rescue ArgumentError
      nil
    end

    # How the file on disk compares with the saves in the history:
    #   :same     it's the text of the last save (the stat matches, or the content)
    #   :older    it's the text of an earlier save (anchor_for gives which)
    #   :changed  something else wrote it
    #   :missing  there's no file
    #   :unknown  nothing has been saved in the history yet
    # The file is read and hashed only when its mtime, size or inode changed.
    # content: the file's text when it has to be decrypted first.
    def file_state(path, content: nil)
      recs = records
      a = anchor(recs)
      return :unknown if a.nil?
      return :missing unless File.file?(path)
      st = File.stat(path)
      return :same if a[:mtime] && a[:mtime] == st.mtime.to_f && a[:size] == st.size && a[:ino] == st.ino
      i = anchor_for(path, recs, content: content)
      return :changed if i.nil?
      recs[i].equal?(a) ? :same : :older
    end

    # The index of the newest anchor whose saved text is the file's content, or nil
    def anchor_for(path, recs = records, content: nil)
      content ||= File.file?(path) ? File.read(path, mode: "rb").force_encoding(Encoding::UTF_8) : nil
      return nil if content.nil?
      sha = Digest::SHA256.hexdigest(content)
      recs.rindex { |r| r[:k] == :anchor && r[:sha] == sha }
    end

    private

    # ── reading ──

    # The parsed file, {header:, base:, records:}, cached until the file changes
    def read
      st = File.exist?(@file) ? File.stat(@file) : nil
      key = st && [st.size, st.mtime.to_r, st.ino]
      return @cache if @cache && @cache_key == key
      @cache_key = key
      @cache = st ? parse(File.binread(@file)) : { header: {}, base: nil, records: [], end: 0 }
    end

    def parse(data)
      # end: where the readable part stops (a crash in the middle of an
      # append leaves a broken block after it)
      out = { header: {}, base: nil, records: [], end: 0 }
      return out unless data.start_with?(MAGIC)
      pos = MAGIC.bytesize
      key = nil
      while pos + HEADER <= data.bytesize
        len, crc, type = data.byteslice(pos, HEADER).unpack("L<L<C")
        break if pos + HEADER + len > data.bytesize
        payload = data.byteslice(pos + HEADER, len)
        break if Zlib.crc32([type].pack("C") + payload) != crc
        pos += HEADER + len
        if type == T_HEADER
          out[:header] = (JSON.parse(payload.force_encoding(Encoding::UTF_8)) rescue {})
          salt = out[:header]["salt"]
          break if salt && @crypt.nil? # encrypted, and no key given
          break if salt.nil? && @crypt # a plaintext history for an encrypted file
          key = salt ? @crypt.key_for([salt].pack("H*")) : nil
          next
        end
        plain = open_box(payload, key)
        break if plain.nil?
        if type == T_BASE
          out[:base] = (Zlib::Inflate.inflate(plain).force_encoding(Encoding::UTF_8) rescue nil)
        elsif type == T_RECORD
          rec = parse_record(plain)
          break if rec.nil?
          out[:records] << rec
        end
      end
      out[:end] = pos
      out
    end

    def parse_record(plain)
      h = JSON.parse(plain.force_encoding(Encoding::UTF_8))
      rec = h.transform_keys(&:to_sym)
      rec[:k] = rec[:k].to_sym
      rec[:cs] = ChangeSet.from_a(rec[:cs]) if rec[:cs]
      rec
    rescue JSON::ParserError, ArgumentError, NoMethodError
      nil
    end

    # ── writing ──

    def append(h)
      # no history yet (or one this key can't read): start one, without a base
      write_all(nil, []) if !exist? || !readable?
      parsed = read # current, so the new record can be added to it
      # A broken block at the end (a crash in the middle of an append): cut it
      # off, or the records added after it would never be read
      if parsed[:end] < File.size(@file)
        if parsed[:end] == 0
          write_all(nil, [])
        else
          File.truncate(@file, parsed[:end])
        end
        parsed = read
      end
      json = record_json(h)
      File.open(@file, "ab") do |io|
        io.write(block(T_RECORD, json, key: write_key))
        io.flush
      end
      # Keep the cache instead of reading the whole file again on the next call
      # (an append per keystroke)
      rec = parse_record(json.dup)
      if rec && parsed.equal?(@cache)
        @cache[:records] << rec
        st = File.stat(@file)
        @cache[:end] = st.size
        @cache_key = [st.size, st.mtime.to_r, st.ino]
      else
        @cache = nil
      end
    end

    # The whole file: header, base copy (if any), records
    def write_all(text, recs)
      FileUtils.mkdir_p(File.dirname(@file))
      salt = nil
      if @crypt
        old = readable? && header["salt"]
        salt = old ? [old].pack("H*") : SecureRandom.random_bytes(16)
      end
      key = salt && @crypt.key_for(salt)
      hdr = { "v" => VERSION }
      hdr["path"] = @path || header["path"] unless self.class.beside?(@file)
      hdr["salt"] = salt&.unpack1("H*")
      data = MAGIC + block(T_HEADER, JSON.generate(hdr), key: nil)
      data << block(T_BASE, Zlib::Deflate.deflate(text.b), key: key) if text
      recs.each { |r| data << block(T_RECORD, record_json(r), key: key) }
      tmp = "#{@file}.tmp#{Process.pid}"
      File.open(tmp, "wb") { |io| io.write(data); io.flush; io.fsync }
      File.rename(tmp, @file)
      @cache = nil
    ensure
      File.delete(tmp) if tmp && File.exist?(tmp)
    end

    # The key the file's records are encrypted with (nil: plaintext)
    def write_key
      salt = header["salt"]
      salt && @crypt ? @crypt.key_for([salt].pack("H*")) : nil
    end

    def record_json(r)
      h = r.transform_keys(&:to_s)
      h["k"] = h["k"].to_s
      h["cs"] = h["cs"].to_a if h["cs"].is_a?(ChangeSet)
      JSON.generate(h)
    end

    def block(type, payload, key:)
      payload = seal(payload.b, key)
      crc = Zlib.crc32([type].pack("C") + payload)
      [payload.bytesize, crc, type].pack("L<L<C") + payload
    end

    def seal(bytes, key)
      return bytes if key.nil?
      require "openssl"
      nonce = SecureRandom.random_bytes(NONCE_LEN)
      c = OpenSSL::Cipher.new("AES-256-GCM").encrypt
      c.key = key
      c.iv = nonce
      ct = c.update(bytes) + c.final
      nonce + c.auth_tag(TAG_LEN) + ct
    end

    def open_box(bytes, key)
      return bytes if key.nil?
      require "openssl"
      return nil if bytes.bytesize < NONCE_LEN + TAG_LEN
      c = OpenSSL::Cipher.new("AES-256-GCM").decrypt
      c.key = key
      c.iv = bytes.byteslice(0, NONCE_LEN)
      c.auth_tag = bytes.byteslice(NONCE_LEN, TAG_LEN)
      c.update(bytes.byteslice(NONCE_LEN + TAG_LEN..)) + c.final
    rescue OpenSSL::Cipher::CipherError
      nil
    end

    # ── replaying ──

    # The undo and redo stacks after recs (no text is needed for that)
    def stacks(recs)
      undos = []
      redos = []
      recs.each { |r| effect(r, undos, redos) }
      [undos, redos]
    end

    # What record r did to the text, as a ChangeSet (nil if nothing: an anchor,
    # or an undo / redo with nothing to undo or redo), updating the stacks
    def effect(r, undos, redos)
      case r[:k]
      when :edit, :external
        if r[:j] && undos.any?
          undos << undos.pop.compose(r[:cs])
        else
          undos << r[:cs]
        end
        redos.clear
        r[:cs]
      when :drop
        undos.pop
        nil
      when :undo
        cs = undos.pop
        redos << cs if cs
        cs&.invert
      when :redo
        cs = redos.pop
        undos << cs if cs
        cs
      end
    end

    # A lambda giving the text after record i (-1: before the first record),
    # from the base copy and the change each record made. nil when no anchor
    # names the base copy.
    def replay(recs, base = base_text)
      return nil if base.nil?
      sha = Digest::SHA256.hexdigest(base)
      start = recs.rindex { |r| r[:k] == :anchor && r[:sha] == sha }
      return nil if start.nil?
      undos = []
      redos = []
      effects = recs.map { |r| effect(r, undos, redos) }
      lambda do |i|
        text = base.dup
        if i > start
          ((start + 1)..i).each { |j| effects[j]&.apply!(text) }
        else
          start.downto(i + 1) { |j| effects[j]&.invert&.apply!(text) }
        end
        text
      end
    end

    # ── the size limit ──

    def records_size(recs)
      over = HEADER + (@crypt ? NONCE_LEN + TAG_LEN : 0)
      recs.sum { |r| over + record_json(r).bytesize }
    end

    # recs rewritten to fit in about 3/4 of limit bytes, keeping the newest undo
    # steps and the whole redo stack. text is the saved text (the state after
    # recs, whose last record is its anchor). The short form:
    #   the kept undo steps as edit records, oldest first, with an anchor after
    #     each whose text equals an earlier save (so file_state still finds it)
    #   the redo stack as edits followed by as many undos
    #   the anchor of this save
    def compact(recs, text, limit)
      undos, redos = stacks(recs)
      anchors = recs.select { |r| r[:k] == :anchor }
      last = anchors.pop
      # the next step to redo is the last of redos; redoing them all, in turn,
      # is redos.reverse
      redo_part = redos.reverse.map { |cs| { k: :edit, cs: cs } } + redos.map { { k: :undo } }
      total = records_size(redo_part + [last])
      sizes = undos.map { |cs| records_size([{ k: :edit, cs: cs }]) }
      total += sizes.sum
      drop = 0
      while drop < undos.size && total > limit * 3 / 4
        total -= sizes[drop]
        drop += 1
      end
      steps = undos.drop(drop)
      # the text before the first kept step, then after each step
      t = text.dup
      steps.reverse_each { |cs| cs.invert.apply!(t) }
      out = []
      add_anchor = lambda do |cur|
        a = anchors.reverse.find { |x| x[:len] == cur.size && x[:lines] == cur.count("\n") && x[:sha] == Digest::SHA256.hexdigest(cur) }
        out << a if a && !out.last.equal?(a)
      end
      add_anchor.call(t)
      steps.each do |cs|
        cs.apply!(t)
        out << { k: :edit, cs: cs }
        add_anchor.call(t)
      end
      out.pop if out.last && out.last[:k] == :anchor && out.last[:sha] == last[:sha]
      out + redo_part + [last]
    end
  end
end
