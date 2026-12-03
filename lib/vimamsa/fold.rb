
module Vimamsa

# Vim-style marker folds ({{{ ... }}}), "extract & stash" model.
#
# When a fold is closed, the whole {{{...}}} block is *removed* from the buffer
# string and stashed in @folds; the block is replaced by a single placeholder
# line. Opening re-inserts the stashed text verbatim. Because the folded text is
# no longer in the buffer string, every path that serialises the buffer to disk
# (Buffer#write_contents_to_file, the edit history) routes through
# #content_for_disk, which re-inflates folds so the file on disk always holds the
# fully expanded text. Closing or opening a fold is an undo step, which keeps
# its fold record (@fold_steps) so undo and redo restore the fold, not just text.
#
# Known v1 limitations (inherent to the extract & stash approach): folded text is
# absent from in-buffer search / replace / LSP while closed, and per-fold state
# does not persist across restart (the {{{ }}} markers do; with
# cnf.fold.start_closed — the default — a reopened file starts fully collapsed,
# otherwise fully expanded). A region that already contains a *closed* fold
# cannot be folded until the inner fold is opened.

# One closed fold. `body` is the exact original block text (the {{{ line through
# the }}} line, trailing newline included) so open/save round-trips byte-for-byte.
FoldRecord = Struct.new(:anchor_id, :label, :body, :nlines)

class Buffer < String
  FOLD_START_RE = /^\s*\{\{\{/
  FOLD_END_RE   = /^\s*\}\}\}/

  def _fold_state
    @folds ||= []
    @fold_anchors ||= {}
    @fold_next_id ||= 0
    # The undo steps that closed or opened a fold: step (ChangeSet) =>
    # [:close | :open, FoldRecord]
    @fold_steps ||= {}.compare_by_identity
  end

  # Drop all fold state. Called whenever the buffer content is replaced
  # wholesale (set_content / revert): the stashed bodies and anchors refer to
  # the old text and would splice garbage into the new one.
  def fold_reset
    @folds = []
    @fold_anchors = {}
    @fold_next_id = 0
    @fold_steps = {}.compare_by_identity
  end

  def _fold_placeholder(label, nlines)
    head = label.empty? ? "{{{" : "{{{ #{label}"
    "#{head}  ⟨#{nlines} lines⟩\n"
  end

  # Return `str` with every top-level {{{...}}} block replaced by a closed-fold
  # placeholder, the bodies stashed as if each fold had been closed by hand.
  # Runs on the raw string *before* it is installed as buffer content
  # (set_content), so anchors are positions in the returned string and no
  # deltas / undo history / modified state are produced. Unbalanced {{{ lines
  # are left as plain text.
  def fold_collapse_all(str)
    fold_reset
    lines = str.lines
    out = +""
    i = 0
    while i < lines.size
      line = lines[i]
      if line =~ FOLD_START_RE
        depth = 1
        j = i + 1
        while j < lines.size
          depth += 1 if lines[j] =~ FOLD_START_RE
          depth -= 1 if lines[j] =~ FOLD_END_RE
          break if depth == 0
          j += 1
        end
        if depth == 0
          body = lines[i..j].join
          label = line.sub(FOLD_START_RE, "").strip
          nlines = body.count("\n")
          anchor_id = (@fold_next_id += 1)
          @fold_anchors[anchor_id] = out.size
          @folds << FoldRecord.new(anchor_id, label, body, nlines)
          out << _fold_placeholder(label, nlines)
          i = j + 1
          next
        end
      end
      out << line
      i += 1
    end
    out
  end

  def fold_line_text(line_i)
    self[line_range(line_i, 1)]
  end

  # :start / :end for a {{{ / }}} line. A closed fold's placeholder line also
  # starts with {{{ but holds the whole block, so it is no marker (nil).
  def _fold_marker(line_i)
    lt = fold_line_text(line_i)
    return :end if lt =~ FOLD_END_RE
    return nil unless lt =~ FOLD_START_RE
    lr = line_range(line_i, 1)
    @fold_anchors.any? { |_id, p| p >= lr.begin && p <= lr.end } ? nil : :start
  end

  # Toggle the fold on line `line_i`. Returns true if the line was a fold-start or
  # a closed-fold placeholder (i.e. this consumed the key); false otherwise, so
  # the caller can run its normal line action.
  def fold_toggle_at(line_i)
    _fold_state
    return false if line_i < 0 || line_i >= @line_ends.size

    lr = line_range(line_i, 1)
    anchor = @fold_anchors.find { |_id, p| p >= lr.begin && p <= lr.end }
    if anchor
      _fold_open(anchor[0])
      return true
    end

    line = fold_line_text(line_i)
    if line =~ FOLD_START_RE
      _fold_close(line_i)
      return true
    end
    if line =~ FOLD_END_RE && (start = _fold_start_for_end(line_i))
      _fold_close(start)
      return true
    end

    false
  end

  # The {{{ line that the }}} on line `end_lpos` closes (nested folds
  # counted), or nil when it has none.
  def _fold_start_for_end(end_lpos)
    depth = 1
    (end_lpos - 1).downto(0) do |i|
      marker = _fold_marker(i)
      depth += 1 if marker == :end
      depth -= 1 if marker == :start
      return i if depth == 0
    end
    nil
  end

  # Close the fold whose start marker is on line `start_lpos`.
  def _fold_close(start_lpos)
    _fold_state
    start_range = line_range(start_lpos, 1)
    start_line = self[start_range]
    label = start_line.sub(FOLD_START_RE, "").strip

    # Find the depth-matched closing }}} line (nested folds counted so an outer
    # fold swallows inner markers as literal text).
    depth = 1
    end_lpos = nil
    i = start_lpos + 1
    while i < @line_ends.size
      marker = _fold_marker(i)
      depth += 1 if marker == :start
      depth -= 1 if marker == :end
      if depth == 0
        end_lpos = i
        break
      end
      i += 1
    end

    if end_lpos.nil?
      message("Unbalanced fold marker: no matching }}}")
      return
    end

    end_range = line_range(end_lpos, 1)
    block_begin = start_range.begin
    block_end = end_range.end            # inclusive; covers the }}} line + its \n

    # v1: refuse to fold a region that already contains a closed fold — its
    # placeholder anchor and stashed body would be orphaned by the extraction.
    if @fold_anchors.values.any? { |p| p > block_begin && p <= block_end }
      message("Cannot fold: region contains a closed fold — open it first")
      return
    end

    body = self[block_begin..block_end]
    nlines = body.count("\n")
    placeholder = _fold_placeholder(label, nlines)

    # One change, so the buffer is never without its final newline in between
    new_undo_group
    cs = history_fold_change { add_change(ChangeSet.replace(block_begin, body, placeholder)) }
    new_undo_group

    anchor_id = (@fold_next_id += 1)
    @fold_anchors[anchor_id] = block_begin
    rec = FoldRecord.new(anchor_id, label, body, nlines)
    @folds << rec
    @fold_steps[cs] = [:close, rec] if cs

    set_pos(block_begin)
  end

  # Open the closed fold identified by `anchor_id`: replace its placeholder line
  # with the stashed body.
  def _fold_open(anchor_id)
    _fold_state
    rec = @folds.find { |f| f.anchor_id == anchor_id }
    pos = @fold_anchors[anchor_id]
    return if rec.nil? || pos.nil?

    # The placeholder is a single line starting at `pos`.
    line_end = self.index("\n", pos) || (self.size - 1)
    ph_len = line_end - pos + 1          # placeholder line incl. its \n

    new_undo_group
    cs = history_fold_change { add_change(ChangeSet.replace(pos, self[pos, ph_len], rec.body)) }
    new_undo_group

    @folds.delete(rec)
    @fold_anchors.delete(anchor_id)
    @fold_steps[cs] = [:open, rec] if cs
    set_pos(pos)
  end

  # Undo and redo of a step that closed or opened a fold: the text change alone
  # would leave the placeholder line as plain text (undoing an open) or a fold
  # record without its placeholder (undoing a close), so the record follows.
  # The placeholder and the block both start where the step's change does.
  def fold_step_undone(cs)
    kind, rec = (@fold_steps || {})[cs]
    return if kind.nil?
    kind == :close ? fold_record_remove(rec) : fold_record_add(rec, cs.first_pos)
  end

  def fold_step_redone(cs)
    kind, rec = (@fold_steps || {})[cs]
    return if kind.nil?
    kind == :close ? fold_record_add(rec, cs.first_pos) : fold_record_remove(rec)
  end

  # Open every closed fold without an undo step (the text on disk is the same),
  # for undoing steps that are in disk positions (buffer_history.rb). Returns
  # what fold_collapse_again needs to close them again: [rec, folded pos,
  # expanded pos, placeholder] per fold.
  def fold_expand_all_quietly
    _fold_state
    list = @folds.map { |r| [r, @fold_anchors[r.anchor_id]] }.reject { |_r, p| p.nil? }.sort_by { |_r, p| p }
    shift = 0
    out = list.map do |rec, pos|
      line_end = self.index("\n", pos) || (self.size - 1)
      ph = self[pos..line_end]
      e = [rec, pos, pos + shift, ph]
      shift += rec.body.size - ph.size
      e
    end
    out.reverse_each { |rec, pos, _e, ph| apply_changeset(ChangeSet.replace(pos, ph, rec.body)) }
    out.each { |rec, *_| fold_record_remove(rec) }
    out
  end

  # Close the folds fold_expand_all_quietly opened, at the same places
  def fold_collapse_again(list)
    list.reverse_each { |rec, _pos, epos, ph| apply_changeset(ChangeSet.replace(epos, rec.body, ph)) }
    list.each { |rec, pos, *_| fold_record_add(rec, pos) }
  end

  def fold_record_add(rec, pos)
    _fold_state
    @folds << rec unless @folds.include?(rec)
    @fold_anchors[rec.anchor_id] = pos
  end

  def fold_record_remove(rec)
    _fold_state
    @folds.delete(rec)
    @fold_anchors.delete(rec.anchor_id)
  end

  # The buffer text with every closed fold re-inflated to its original block.
  # Used for all disk writes so the extract & stash model never loses folded
  # text. Does not mutate the live (folded) buffer.
  def content_for_disk
    _fold_state
    return self.to_s if @folds.empty?

    result = self.to_s.dup
    # Process placeholders back-to-front so earlier offsets stay valid.
    @folds.sort_by { |f| -(@fold_anchors[f.anchor_id] || -1) }.each do |rec|
      pos = @fold_anchors[rec.anchor_id]
      next if pos.nil? || pos > result.size

      lb = pos > 0 ? result.rindex("\n", pos - 1) : nil
      lb = lb ? lb + 1 : 0
      le = result.index("\n", pos) || (result.size - 1)

      # Safety: only splice if the anchored line still looks like a placeholder.
      # If the user deleted the placeholder line, the body was intentionally
      # dropped — leave the (already-collapsed) text as is.
      next unless result[lb..le] =~ FOLD_START_RE

      result[lb..le] = rec.body
    end
    result
  end
end
end # module Vimamsa
