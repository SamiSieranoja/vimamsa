
module Vimamsa
# Operations that change the content of the buffer
# e.g. insert, delete

class Buffer < String

  # A change made by the user or by an action: apply it and record it for undo.
  # Returns the applied changeset (deletes filled in), or nil if it was
  # refused (read-only page, or a changeset that doesn't fit the text).
  def add_change(cs, auto_update_cpos = false)
    if @read_only
      message("This page is read-only")
      return nil
    end
    @t_modified = Time.now
    cs = hpt_adjust_delete(cs) if @hpt_hidden && !@hpt_adjusting
    hist = history_before_change
    cs = apply_changeset(cs, auto_update_cpos)
    return nil if cs.nil?
    return cs if cs.empty?

    @edit_version += 1
    @redo_stack = []
    @history_redo_unlogged = 0
    history_change_made

    # cnf.undo.insert_one_step: no time-based steps inside an Insert session
    unless @macro_group_active || (cnf.undo.insert_one_step? && vma.kbd&.get_mode == :insert)
      if @last_delta_time && (Time.now - @last_delta_time) > cnf.undo.group_threshold!
        new_undo_group
      end
    end
    new_step = @current_group.empty?
    @current_group << cs
    history_after_change(cs, new_step, hist)
    @last_delta_time = Time.now
    if self[-1] != "\n"
      add_change(ChangeSet.insert(self.size, "\n"))
    end
    reset_larger_cpos #TODO: correct here?
    refresh_title
    hpt_remove_empty_pairs(cs) if @hpt_hidden && !@hpt_adjusting && cs.each_edit.all? { |_p, _r, i| i.empty? }
    cs
  end

  # Build a changeset for the current text and apply it as one change:
  #   buf.change { |c| c.retain(6).delete("world").insert("there!") }
  def change(auto_update_cpos = false)
    cs = ChangeSet.new
    cs.version = @version
    yield cs
    add_change(cs, auto_update_cpos)
  end

  # Delete len characters at pos, as one change. A delete past the end of the
  # text is cut there; a position outside the text does nothing.
  def delete_chars(pos, len, auto_update_cpos = false)
    return nil if pos < 0 || pos >= self.size || len <= 0
    len = [len, self.size - pos].min
    add_change(ChangeSet.delete(pos, self[pos, len]), auto_update_cpos)
  end

  # Insert text at pos, as one change; a position outside the text does nothing.
  def insert_chars(pos, text, auto_update_cpos = false)
    return nil if pos < 0 || pos > self.size || text.to_s.empty?
    add_change(ChangeSet.insert(pos, text), auto_update_cpos)
  end

  # Indents whole buffer using external program
  def auto_format()
    ftype = get_file_type()
    formatters = cnf.auto_format.formatters!
    fmt = formatters&.fetch(ftype, nil)
    if fmt.nil?
      message("No auto-format handler for file of type: #{ftype}")
      return
    end

    tmppos = @pos
    message("Auto format #{@fname}")

    ext  = fmt[:ext] || ""
    file = Tempfile.new(["vmaformat", ext])
    file.write(self.to_s)
    file.flush

    cmd = fmt[:cmd] % { file: Shellwords.escape(file.path) }
    debug cmd

    ignore_exit = fmt[:ignore_exit_code]
    bufc = nil
    case fmt[:mode]
    when :inplace
      ok = system("bash", "-c", cmd)
      bufc = IO.read(file.path) if ok || ignore_exit
    when :stdout
      outfile = Tempfile.new("vmaformat_out")
      ok = system("bash", "-c", "#{cmd} > #{Shellwords.escape(outfile.path)}")
      bufc = IO.read(outfile.path) if ok || ignore_exit
      outfile.close; outfile.unlink
    else
      message("Unknown auto-format mode: #{fmt[:mode]}")
    end

    file.close; file.unlink

    unless bufc
      message("Auto-format command failed for #{ftype}")
      return
    end

    self.update_content(bufc)
    @pos = tmppos.clamp(0, [self.size - 1, 0].max)
    center_on_current_line
  end

  # Create a new line after current line and insert text on that line
  def put_to_new_next_line(txt)
    l = current_line_range()
    insert_txt_at(txt, l.end + 1)
    set_pos(l.end + 1)
  end

  # Whether text is what the editor copied as whole lines (the unnamed
  # register): text from other programs, read from the system clipboard, is
  # put as characters. entry: the unnamed register when the paste started.
  def register_linewise?(text, entry = vma.registers['"'])
    !entry.nil? && entry.linewise && entry.text == text
  end

  # Start asynchronous read of system clipboard
  def paste_start(at, register, overwrite: false)
    @clipboard_paste_running = true

    # Capture the insertion point now: read_text_async returns immediately and
    # the callback fires on a later main-loop turn, by which time the cursor
    # may have moved (queued keystroke, mouse click, etc). Without this the
    # paste would land at wherever the cursor happens to be when the clipboard
    # data finally arrives.
    ipos = @pos
    entry = vma.registers['"']

    clipboard = vma.gui.window.display.clipboard
    clipboard.read_text_async do |_clipboard, result|
      begin
        text = _clipboard.read_text_finish(result)
      rescue GLib::ErrorInfo => ex # any GLib error
        # Not text, or empty (nothing copied, or no clipboard: headless):
        # put what the editor copied itself, if anything
        debug "clipboard read failed: #{ex.class}: #{ex.message}"
        if entry && !entry.text.to_s.empty?
          paste_finish(entry.text, at, register, overwrite: overwrite, ipos: ipos, paste_lines: entry.linewise)
        else
          @clipboard_paste_running = false
          message("Nothing to paste")
        end
      else
        # The system clipboard has the copy without hidden marks (Clipboard#set):
        # put the register's text, marks included
        if entry && text != entry.text && entry.text.to_s.match?(/[⦁╱❙◼⟦]/) && hpt_plain_text(entry.text) == text
          text = entry.text
        end
        paste_finish(text, at, register, overwrite: overwrite, ipos: ipos, paste_lines: register_linewise?(text, entry))
      end
    end
    return nil
  end

  # ipos/paste_lines: when given, the cursor position and whether to put
  # whole lines, captured when the paste was started (see paste_start). nil
  # means the live cursor, and whole lines if text is what the editor copied
  # as lines (register_linewise?).
  def paste_finish(text, at, register, overwrite: false, ipos: nil, paste_lines: nil)
    debug "PASTE: #{text}"

    @paste_lines = paste_lines.nil? ? register_linewise?(text) : paste_lines
    if !ipos.nil?
      # Clamp in case the buffer shrank during the async window.
      set_pos(ipos.clamp(0, [size - 1, 0].max))
    end

    text = sanitize_input(text)

    vma.clipboard << text

    if text == ""
      @clipboard_paste_running = false
      return
    end

    cursor_at_start = cnf.paste.cursor_at_start!

    if overwrite && !@paste_lines
      # Delete as many chars forward as we are about to insert, stopping before newline
      line_end = current_line_range.last - 1  # position of last char before \n
      n = [text.size, [line_end - @pos + 1, 0].max].min
      delete_chars(@pos, n) if n > 0
      insert_txt_at(text, @pos)
      set_pos(cursor_at_start ? @pos : @pos + text.size - 1)
    elsif @paste_lines
      debug "PASTE LINES"
      if at == BEFORE
        l = current_line_range()
        insert_txt_at(text, l.begin)
        set_pos(l.begin)
      else
        put_to_new_next_line(text)
        set_pos(@pos) if cursor_at_start
      end
    else
      debug "PASTE !LINES"
      if at_end_of_buffer? or at_end_of_line? or at == BEFORE
        pos = @pos
      else
        pos = @pos + 1
      end
      insert_txt_at(text, pos)
      set_pos(cursor_at_start ? pos : pos + text.size)
    end
    set_pos(@pos)
    vma.buf.view.after_action # redraw
    @clipboard_paste_running = false
  end

  def paste_over(at = AFTER, register = nil)
    paste_register(at, register, overwrite: true)
  end

  def paste(at = AFTER, register = nil)
    paste_register(at, register)
  end

  # Put a register (registers.rb): register (a name), else the one selected
  # with "x, else the unnamed one. The unnamed register and "+ / "* read the
  # system clipboard, so text copied in other programs is put too.
  def paste_register(at, register = nil, overwrite: false)
    reg = (register || vma.registers.take_pending || '"').to_s
    if ['"', "+", "*"].include?(reg)
      if vma.macro.running_macro
        # Macros can't wait for the asynchronous read: use the editor's copy
        paste_finish(vma.clipboard.get(), at, reg, overwrite: overwrite)
      else
        paste_start(at, reg, overwrite: overwrite)
      end
    else
      e = vma.registers[reg]
      if e.nil?
        message("Register #{reg} is empty")
        return false
      end
      paste_finish(e.text, at, reg, overwrite: overwrite, paste_lines: e.linewise)
    end
    return true
  end

  # Insert mode ctrl-r x: insert the text of register x at the cursor
  def insert_register(name)
    e = vma.registers[name]
    return false if e.nil? || e.text.empty?
    insert_txt(e.text)
    true
  end

  # The whole word under the cursor (letters, digits, _) is incremented the
  # same way whichever of its characters the cursor is on: var17 -> var18,
  # true -> false (flip_term). Off a word, or nothing to increment: no change.
  def increment_current_word()
    debug "increment_current_word", 2
    p = @pos
    return if !is_legal_pos(p)
    range = word_range_at(p)
    return message("No word under the cursor") if range.nil?
    word = self[range]
    rep = flip_term(word)
    return message("Nothing to increment in '#{word}'") if rep.nil?
    debug [word, range].to_s, 2
    replace_range(range, rep)
  end

  WORD_CHAR = /[[:alnum:]_]/

  # Range of the run of word characters around pos, or nil when pos is not on
  # one.
  def word_range_at(pos)
    return nil unless self[pos]&.match?(WORD_CHAR)
    first = pos
    first -= 1 while first > 0 && self[first - 1].match?(WORD_CHAR)
    last = pos
    last += 1 while last + 1 < size && self[last + 1].match?(WORD_CHAR)
    first..last
  end

  def complete_current_word(rep)
    debug "complete_current_word", 2
    p = @pos - 1
    return if !is_legal_pos(p)
    (word, range) = get_word_in_pos(p, boundary: :word)
    debug [word, range].to_s, 2
    endpos = range.begin + rep.size
    replace_range(range, rep)
    set_pos(endpos)
  end

  # Replace the text in range with text, as one change
  def replace_range(range, text)
    # add_change restores the final "\n" of the buffer if the range deleted it
    text = text.delete_suffix("\n") if range.last >= self.size - 1
    old = self[range.first..range.last]
    return if old.nil?
    add_change(ChangeSet.replace(range.first, old, text.to_s.dup.force_encoding("UTF-8")))
    calculate_line_and_column_pos
  end

  def delete2(range_id, mark = nil)
    range = get_range(range_id, mark: mark)
    return false if range == nil
    debug "RANGE"
    debug range.inspect
    debug range.inspect
    debug "------"
    # Flash the range first so it is visible before the text is removed. When
    # flashing is inactive (tests, config off) the block runs synchronously.
    Gui.flash_range(self, range) do
      delete_range(range.first, range.last)
      set_pos([range.first, @pos].min)
    end
    return true
  end

  def delete(op, x = nil)
    # Delete selection
    if op == SELECTION && visual_mode?
      (startpos, endpos) = get_visual_mode_range2
      delete_range(startpos, endpos, x)
      @pos = [@pos, @selection_start].min
      if vma.kbd.get_mode == :visual
        end_visual_mode
      else
        end_selection
      end
      #return

      # Delete current char
    elsif op == CURRENT_CHAR_FORWARD
      return if @pos >= self.size - 1 # May not delete last '\n'
      delete_chars(@pos, 1)

      # Delete current char and then move backward
    elsif op == CURRENT_CHAR_BACKWARD
      delete_chars(@pos, 1)
      @pos -= 1

      # Delete the char before current char and move backward
    elsif op == BACKWARD_CHAR and @pos > 0
      delete_chars(@pos - 1, 1)
      @pos -= 1
    elsif op == FORWARD_CHAR
      delete_chars(@pos + 1, 1)
    end
    set_pos(@pos)
    #recalc_line_ends
    calculate_line_and_column_pos

    if vma.kbd&.get_mode == :insert
      v = (self.view rescue nil)
      v.autocp_on_delete if v.respond_to?(:autocp_on_delete)
    end
  end

  # Move the text in range (inclusive, like get_visual_mode_range) so that it
  # starts at insertion point target of the current text, with the cursor at
  # its new start. One undo step; the clipboard is left alone. Returns the
  # moved text's new range, or nil when target is inside (or right after) the
  # range, i.e. nothing would move.
  def move_text(range, target)
    s, e = range.begin, range.end
    return nil if s > e or target.nil? or (target >= s and target <= e + 1)
    txt = self[s..e]
    new_undo_group
    delete_chars(s, txt.size)
    t = target > e ? target - txt.size : target
    insert_chars(t, txt)
    new_undo_group
    calculate_line_and_column_pos
    set_pos(t)
    return t..(t + txt.size - 1)
  end

  # Delete [startpos, endpos]. register: put the text in the registers and
  # the clipboard (false for edits that only replace text, like a case change).
  def delete_range(startpos, endpos, x = nil, register: true)
    s = self[startpos..endpos]
    if startpos > endpos or s == ""
      return
    end
    if x == :append
      debug "APPEND"
      s += "\n" + vma.clipboard.get()
    end
    vma.clipboard.set(s, kind: :delete) if register
    delete_chars(startpos, endpos - startpos + 1)
    #recalc_line_ends
    calculate_line_and_column_pos
  end

  def delete_line()
    num_lines = get_repeat_num()
    lrange = line_range(@lpos, num_lines)
    s = self[lrange]
    delete_chars(lrange.begin, lrange.end - lrange.begin + 1)
    vma.clipboard.set(s, linewise: true, kind: :delete)
    update_pos(lrange.begin)
    #recalc_line_ends
  end

  def insert_tab
    if visual_mode?
      indent_selection
      return
    end
    convert = cnf.tab.to_spaces_default?
    convert = true if cnf.tab.to_spaces_languages?.include?(@lang)
    convert = false if cnf.tab.to_spaces_not_languages?.include?(@lang)
    tw = cnf.tab.width!
    if convert
      indent_to = (@cpos / tw) * tw + tw
      indentdiff = indent_to - @cpos
      insert_txt(" " * indentdiff)
    else
      insert_txt("\t")
    end
  end

  def insert_image_after_current_line(fname)
    lr = current_line_range()
    a = "⟦img:#{fname}⟧\n"
    b = " \n"
    txt = a + b
    insert_txt_at(txt, lr.end + 1)
    buf.view.handle_deltas
    imgpos = lr.end + 1 + a.size
    add_image(fname, imgpos)
  end
end
end # module Vimamsa
