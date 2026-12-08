module Vimamsa
# Hidden-markup mode for hyperplaintext (doc/terminal_buttons_plan.md, part 2
# and 3). Per buffer (Buffer#hpt_hidden, C , /): the marks ⦁ ╱ around
# bold/italic, ❙ around titles, the ◼ heading prefix and the brackets of
# plain ⟦file⟧ links are hidden with the invisible GTK tag; ⟦sh:…⟧, ⟦sh!:…⟧
# and ⟦run:…⟧ links are drawn as buttons. The Buffer, the GTK buffer and the
# file keep the text as it is (a button's anchor takes the place of its ⟦ in
# the GTK buffer, so offsets stay the same).
#
# The cursor never rests on a hidden char (hpt_skip_hidden_marks), j/k keep
# the visible column (Buffer#hpt_move_vertical), and deletes keep the style
# marks of the text that remains (Buffer#hpt_adjust_delete). A button is one
# char: deleting any part of it deletes the whole link.
#
# ⟦sh:LABEL|COMMAND|CWD⟧ links run through the handler the terminal module
# registers (hpt_register_link_handler); without it, buttons are dimmed.

# What is hidden, per line. :pair hides the first and last char of the match.
HPT_MARKS = [
  [:bold, /⦁[^⦁\n]*⦁/, :pair],
  [:italic, /╱[^╱\n]*╱/, :pair],
  [:title, /\A❙[^\n]*❙/, :pair],
]
HPT_HEADING_RE = /\A◼+ ?(?=[^◼\n])/
HPT_LINK_RE = /⟦[^⟧\n]*⟧/
HPT_BUTTON_KINDS = %w[sh sh! run]

# Marks of one line (without its "\n"):
#   hidden:  sorted columns of the hidden chars
#   pairs:   [open, close] columns of mark pairs (bold, italic, title, links)
#   units:   [start, end) column ranges that are deleted only whole (heading prefix)
#   buttons: [start, end, kind, body] (body: the link without ⟦kind: and ⟧);
#            start (the ⟦) is where the button is drawn
def hpt_line_info(line)
  $hpt_line_cache ||= {}
  c = $hpt_line_cache[line]
  return c if c
  $hpt_line_cache.clear if $hpt_line_cache.size > 5000
  pairs = []
  units = []
  buttons = []
  line.to_enum(:scan, HPT_LINK_RE).each do
    m = Regexp.last_match
    s, e = m.begin(0), m.end(0)
    inner = m[0][1..-2]
    if (km = inner.match(/\A(sh!|sh|run):/)) && HPT_BUTTON_KINDS.include?(km[1])
      buttons << [s, e, km[1], inner[km[0].size..]]
    elsif !inner.start_with?("img:", "audio:")
      pairs << [s, e - 1]
    end
  end
  in_button = ->(col) { buttons.any? { |s, e| col >= s && col < e } }
  HPT_MARKS.each do |_name, re, _kind|
    line.to_enum(:scan, re).each do
      m = Regexp.last_match
      next if in_button.call(m.begin(0))
      pairs << [m.begin(0), m.end(0) - 1]
    end
  end
  if (m = line.match(HPT_HEADING_RE))
    units << [0, m.end(0)]
  end
  hidden = pairs.flatten
  units.each { |s, e| hidden.concat((s...e).to_a) }
  buttons.each { |s, e| hidden.concat(((s + 1)...e).to_a) }
  r = { hidden: hidden.uniq.sort, pairs: pairs, units: units, buttons: buttons }
  $hpt_line_cache[line.dup.freeze] = r
end

# { label:, command:, cwd: } of a ⟦sh:…⟧ body "LABEL|COMMAND|CWD". The label
# ends at the first |. The last |-field is the cwd if it starts with cwd= (an
# empty one is the default), or without cwd= if it looks like a directory
# (starts with / ~ or ., no spaces), or if it's empty (a trailing |).
# Without a command, the label is the command.
def hpt_parse_sh(body)
  label, rest = body.split("|", 2)
  label = label.to_s.strip
  return { label: label, command: label, cwd: nil } if rest.nil? || rest.strip.empty?
  parts = rest.split("|", -1)
  cwd = nil
  if parts.size >= 2
    last = parts[-1].strip
    if last.start_with?("cwd=")
      cwd = last[4..].strip
      parts.pop
    elsif last.empty? || last.match?(%r{\A[/~.]\S*\z})
      cwd = last
      parts.pop
    end
  end
  cwd = nil if cwd && cwd.empty?
  command = parts.join("|").strip
  command = label if command.empty?
  { label: label.empty? ? command : label, command: command, cwd: cwd }
end

# The text with the hidden marks taken out, buttons as their labels (the
# system clipboard gets this when copying from a buffer in hidden mode)
def hpt_plain_text(str)
  str.split("\n", -1).map { |line|
    info = hpt_line_info(line)
    out = +""
    hidden = info[:hidden]
    bstart = info[:buttons].to_h { |s, e, kind, body| [s, [e, kind, body]] }
    i = 0
    while i < line.size
      if (bt = bstart[i])
        e, kind, body = bt
        out << (kind == "run" ? body.split("|", 2)[1].to_s : hpt_parse_sh(body)[:label])
        i = e
        next
      end
      out << line[i] unless hidden.include?(i)
      i += 1
    end
    out
  }.join("\n")
end

# Handlers for button kinds ("sh" handles sh and sh!), registered by modules
def hpt_register_link_handler(kind, handler)
  ($hpt_link_handlers ||= {})[kind] = handler
end

def hpt_unregister_link_handler(kind)
  $hpt_link_handlers&.delete(kind)
end

def hpt_link_handler(kind)
  $hpt_link_handlers&.[](kind == "sh!" ? "sh" : kind)
end

# Runs the ⟦kind:body⟧ link of buffer b
def hpt_activate_link(kind, body, b = vma.buf)
  if kind == "run"
    return hpt_run_link(body)
  end
  h = hpt_link_handler(kind)
  if h.nil?
    message("Command buttons need the Terminal module (Settings ▸ Modules)")
    return false
  end
  h.call(kind, hpt_parse_sh(body), b)
end

# The button link at buffer position pos, as [start, end, kind, body] in
# buffer offsets, or nil
def hpt_button_at(b, pos)
  ls = b.get_line_start(pos)
  le = b.index("\n", pos) || b.size
  hpt_line_info(b[ls...le])[:buttons].each do |s, e, kind, body|
    return [ls + s, ls + e, kind, body] if pos >= ls + s && pos < ls + e
  end
  nil
end

class Buffer < String
  attr_reader :hpt_hidden
  # [anchor, widget, start offset when made] of the buttons drawn in hidden mode
  attr_accessor :hpt_buttons

  def hpt_hidden=(on)
    on = !!on
    return if on == !!@hpt_hidden
    @hpt_hidden = on
    hpt_markup_watch
    hpt_retag(0, size) if on
    hpt_untag_all unless on
  end

  # [start, end) of line l's text (without "\n")
  def hpt_line_range(l)
    s = l == 0 ? 0 : @line_ends[l - 1] + 1
    e = l < @line_ends.size ? @line_ends[l] : size
    [s, e]
  end

  def hpt_info_at(pos)
    ls = get_line_start(pos)
    le = index("\n", pos) || size
    [ls, hpt_line_info(self[ls...le])]
  end

  def hpt_hidden_at?(pos)
    return false unless @hpt_hidden
    return false if pos < 0 || pos >= size || self[pos] == "\n"
    ls, info = hpt_info_at(pos)
    info[:hidden].include?(pos - ls)
  end

  # Column (in visible chars) of column col of line l
  def hpt_visible_col(l, col)
    s, e = hpt_line_range(l)
    hidden = hpt_line_info(self[s...e])[:hidden]
    col - hidden.count { |c| c < col }
  end

  # The raw column of visible column vcol on line l (its last visible char
  # if the line is shorter)
  def hpt_raw_col(l, vcol)
    s, e = hpt_line_range(l)
    line = self[s...e]
    hidden = hpt_line_info(line)[:hidden]
    visible = (0...line.size).reject { |c| hidden.include?(c) }
    return line.size if visible.empty?
    visible[[vcol, visible.size - 1].min]
  end

  # j/k in hidden mode: the same visible column (a goal kept while moving up
  # and down, as @larger_cpos is otherwise)
  def hpt_move_vertical(direction)
    nl = direction == FORWARD_LINE ? @lpos + 1 : @lpos - 1
    return if nl < 0 || nl >= @line_ends.size
    vc = hpt_visible_col(@lpos, @cpos)
    @hpt_goal = vc unless @hpt_goal_pos == @pos && @hpt_goal
    @hpt_goal = [@hpt_goal, vc].max
    @lpos = nl
    @cpos = hpt_raw_col(nl, @hpt_goal)
    calculate_pos_from_cpos_lpos(false)
    @hpt_goal_pos = @pos
  end

  # A delete in hidden mode (Buffer#add_change): a single hidden char
  # (backspace onto a mark) becomes the visible char before it; a delete that
  # touches a button takes the whole link; one mark of a pair (or part of a
  # heading prefix) in the range is kept, so the text left keeps its style.
  def hpt_adjust_delete(cs)
    edits = cs.each_edit.to_a
    return cs unless edits.size == 1
    pos, removed, inserted = edits[0]
    return cs unless inserted.empty?
    len = removed.is_a?(Integer) ? removed : removed.size
    return cs if len <= 0
    a, b = pos, pos + len
    if len == 1 && hpt_hidden_at?(a) && hpt_button_at(self, a).nil?
      p = a
      p -= 1 while p > 0 && hpt_hidden_at?(p)
      if hpt_hidden_at?(p)
        # nothing visible before it (a mark at the start of the buffer): the
        # visible char after it, as x on it would, or nothing
        p = a
        p += 1 while p < size && hpt_hidden_at?(p)
        if p >= size || self[p] == "\n"
          out = ChangeSet.new
          out.version = cs.version
          return out
        end
      elsif self[p] == "\n" && p < a - 1
        return cs
      end
      a, b = p, p + 1
    end
    first_l = get_line_and_col_pos(a)[0]
    last_l = get_line_and_col_pos([b - 1, a].max)[0]
    keep = []
    (first_l..last_l).each do |l|
      ls, le = hpt_line_range(l)
      info = hpt_line_info(self[ls...le])
      info[:buttons].each do |s, e|
        if ls + s < b && ls + e > a
          a = [a, ls + s].min
          b = [b, ls + e].max
        end
      end
    end
    (first_l..last_l).each do |l|
      ls, le = hpt_line_range(l)
      info = hpt_line_info(self[ls...le])
      info[:pairs].each do |o, c|
        io = ls + o >= a && ls + o < b
        ic = ls + c >= a && ls + c < b
        keep << (io ? ls + o : ls + c) if io != ic
      end
      info[:units].each do |s, e|
        inside = (s...e).map { |x| ls + x }.select { |x| x >= a && x < b }
        keep.concat(inside) if inside.any? && inside.size < e - s
      end
    end
    keep = keep.uniq.sort
    return cs if keep.empty? && a == pos && b == pos + len
    out = ChangeSet.new
    out.version = cs.version
    out.retain(a)
    i = a
    while i < b
      if keep.include?(i)
        j = i
        j += 1 while j < b && keep.include?(j)
        out.retain(j - i)
      else
        j = i
        j += 1 while j < b && !keep.include?(j)
        out.delete(self[i...j])
      end
      i = j
    end
    out
  end

  # After a delete in hidden mode: a mark pair the delete left with nothing
  # between (⦁⦁, ╱╱, ⟦⟧, ❙❙ at a line start) goes too. Only at the delete:
  # an empty pair elsewhere on the line stays.
  def hpt_remove_empty_pairs(cs)
    pos = nil
    cs.each_edit { |p, _r, _i| pos ||= p }
    return if pos.nil? || pos < 1
    a = pos - 1
    pair = self[a, 2]
    return unless pair.match?(/\A(⦁⦁|╱╱|⟦⟧)\z/) || (pair == "❙❙" && (a == 0 || self[a - 1] == "\n"))
    @hpt_adjusting = true
    add_change(ChangeSet.delete(a, pair))
  ensure
    @hpt_adjusting = false
  end

  def hpt_adjusting?
    @hpt_adjusting
  end

  # Apply changes as they are, without the hidden-markup adjustments (a
  # reload from disk, a recovery, auto-format: not the user's edits)
  def hpt_raw_changes
    old = @hpt_adjusting
    @hpt_adjusting = true
    yield
  ensure
    @hpt_adjusting = old
  end

  # Hide the marks and draw the buttons of the lines from..to (offsets)
  def hpt_retag(from, to)
    v = view
    return if v.nil? || !@hpt_hidden
    from = from.clamp(0, [size - 1, 0].max)
    to = to.clamp(from, size)
    first_l = get_line_and_col_pos(from)[0]
    last_l = get_line_and_col_pos([to, size - 1].min)[0]
    s0 = hpt_line_range(first_l)[0]
    e0 = hpt_line_range(last_l)[1]
    vbuf = v.buffer
    hpt_remove_buttons(s0, e0 + 1)
    tag = hpt_hidden_tag(vbuf)
    vbuf.remove_tag(tag, vbuf.get_iter_at(offset: s0), vbuf.get_iter_at(offset: e0))
    (first_l..last_l).each do |l|
      ls, le = hpt_line_range(l)
      info = hpt_line_info(self[ls...le])
      info[:buttons].each { |s, _e, kind, body| hpt_add_button(ls + s, kind, body) }
      runs_of(info[:hidden]).each do |a, b|
        vbuf.apply_tag(tag, vbuf.get_iter_at(offset: ls + a), vbuf.get_iter_at(offset: ls + b))
      end
    end
  end

  # [[start, end)] runs of consecutive integers
  def runs_of(cols)
    out = []
    cols.each do |c|
      if out.any? && out[-1][1] == c
        out[-1][1] = c + 1
      else
        out << [c, c + 1]
      end
    end
    out
  end

  def hpt_untag_all
    v = view
    return if v.nil?
    hpt_remove_buttons(0, size + 1)
    vbuf = v.buffer
    vbuf.remove_tag(hpt_hidden_tag(vbuf), vbuf.start_iter, vbuf.end_iter)
  end

  # The button's anchor takes the place of the link's ⟦ in the GTK buffer
  def hpt_add_button(at, kind, body)
    v = view
    vbuf = v.buffer
    it = vbuf.get_iter_at(offset: at)
    return if it.child_anchor
    v.replace_char_with_anchor(at) do |anchor|
      info = kind == "run" ? { label: body.split("|", 2)[1].to_s.strip, command: nil } : hpt_parse_sh(body)
      btn = Gtk::Button.new(label: info[:label].to_s.empty? ? body : info[:label])
      btn.focus_on_click = false
      btn.set_cursor_from_name("pointer")
      btn.add_css_class("help-run-button")
      btn.add_css_class("hpt-button")
      btn.valign = :baseline_center rescue nil
      if kind != "run" && hpt_link_handler(kind).nil?
        btn.add_css_class("hpt-button-disabled")
        btn.tooltip_text = "Needs the Terminal module (Settings ▸ Modules)\n$ #{info[:command]}"
      elsif kind != "run"
        btn.tooltip_text = "$ #{info[:command]}#{info[:cwd] ? "   (in #{info[:cwd]})" : ""}"
      end
      bufo = self
      btn.signal_connect("clicked") do
        st = vbuf.get_iter_at(anchor: anchor).offset
        bt = hpt_button_at(bufo, st)
        hpt_activate_link(bt[2], bt[3], bufo) if bt
      end
      (@hpt_buttons ||= []) << [anchor, btn]
      btn
    end
    hpt_button_css
  end

  # Buttons whose anchor is in from...to go; their ⟦ comes back
  def hpt_remove_buttons(from, to)
    return if @hpt_buttons.nil? || view.nil?
    vbuf = view.buffer
    keep = []
    @hpt_buttons.each do |anchor, btn|
      next if anchor.deleted?
      at = vbuf.get_iter_at(anchor: anchor).offset
      if at >= from && at < to
        view.restore_anchor_char(at, self[at] || "⟦")
      else
        keep << [anchor, btn]
      end
    end
    @hpt_buttons = keep
  end
end

def hpt_button_css
  return if $hpt_button_css || Gdk::Display.default.nil?
  help_button_refresh_css if $help_button_css_provider.nil?
  $hpt_button_css = Gtk::CssProvider.new
  $hpt_button_css.load(data: <<~CSS)
    button.hpt-button-disabled { opacity: 0.45; border: 1px dashed; }
  CSS
  Gtk::StyleContext.add_provider_for_display(Gdk::Display.default, $hpt_button_css,
                                             Gtk::StyleProvider::PRIORITY_USER + 2)
end

# Moves the cursor of b off a hidden char, on in the direction it moved (a
# step onto a hidden char would look like no move). Help pages (read-only)
# hide only ⦁; hidden-markup mode, all marks. Moving on may end on the line
# end, as l does anyway.
def hpt_skip_hidden_marks(b)
  return if b.nil?
  return unless b.hpt_hidden || b.read_only
  hidden = b.hpt_hidden ? ->(p) { b.hpt_hidden_at?(p) } : ->(p) { HPT_HIDDEN_MARKS.match?(b[p].to_s) }
  $hpt_mark_last_pos ||= {}
  last = $hpt_mark_last_pos[b.id] || 0
  pos = b.pos
  if hidden.call(pos)
    dir = pos < last ? -1 : 1
    # can step on: forward up to the last char, back down to 0
    room = ->(q, d) { d > 0 ? q < b.size - 1 : q > 0 }
    p = pos
    p += dir while room.(p, dir) && hidden.call(p)
    # Back past the marks at a line's start (0, h): the line's first visible
    # char, not the end of the line above
    if dir < 0 && p < pos && b[p] == "\n"
      dir = 1
      p = pos
      p += dir while room.(p, dir) && hidden.call(p)
    end
    # at the start or end of the buffer: the other way
    p -= dir while room.(p, -dir) && hidden.call(p)
    b.set_pos(p) if p != b.pos
  end
  $hpt_mark_last_pos[b.id] = b.pos
end

# Registered once: keeps the cursor off hidden chars and the command overlay
# up to date after each key action, and the tags after each change.
def hpt_markup_watch
  return if $hpt_markup_watched
  $hpt_markup_watched = true
  hpt_watch_run_buttons
  vma.kbd.on(:action_handled) { |_trail, _action| hpt_update_command_hint(vma.buf) }
  vma.hook.register(:view_content_set, proc { |v| b = v.bufo; b.hpt_retag(0, b.size) if b&.hpt_hidden })
  vma.hook.register(:change_buffer, proc { |b| hpt_update_command_hint(nil); hpt_update_status(b) })
end

# The full command of the button under the cursor, in a small overlay below it
def hpt_update_command_hint(b)
  bt = b && b.hpt_hidden && hpt_button_at(b, b.pos)
  text = nil
  if bt && bt[0] == b.pos
    if bt[2] == "run"
      text = "action: #{bt[3].split("|", 2)[0]}"
    else
      i = hpt_parse_sh(bt[3])
      text = "$ #{i[:command]}#{i[:cwd] ? "   (in #{i[:cwd]})" : ""}#{bt[2] == "sh!" ? "   output only" : ""}"
    end
  end
  hpt_command_hint.show_text(text, b)
end

def hpt_command_hint
  $hpt_command_hint ||= HptCommandHint.new
end

# The cursor moved without a key action (a mouse click): off hidden marks,
# and the command overlay for the button it is on, or none
def hpt_cursor_moved(b)
  return if b.nil?
  if b.hpt_hidden
    # a click on a button's (hidden) link text: onto the button
    bt = hpt_button_at(b, b.pos)
    b.set_pos(bt[0]) if bt && bt[0] != b.pos
    hpt_skip_hidden_marks(b)
  end
  hpt_update_command_hint(b) if b.hpt_hidden || $hpt_command_hint&.text
end

# The shift! picker's overlay: its own widget, so the command hint (hidden
# after each key action when the cursor isn't on a button) leaves it alone
def hpt_char_picker
  $hpt_char_picker ||= HptCommandHint.new
end

class HptCommandHint
  attr_reader :widget, :text

  def initialize
    @widget = Gtk::Label.new
    @widget.halign = :start
    @widget.valign = :start
    @widget.can_target = false
    @widget.add_css_class("hpt-command-hint")
    css = Gtk::CssProvider.new
    css.load(data: <<~CSS)
      .hpt-command-hint { background-color: rgba(20, 26, 34, 0.95); color: #ffffff;
        border: 1px dashed rgba(255, 255, 255, 0.8); border-radius: 6px; padding: 1px 8px;
        font-family: monospace; }
    CSS
    @widget.style_context.add_provider(css, Gtk::StyleProvider::PRIORITY_APPLICATION)
    @widget.visible = false
  end

  def show_text(text, b)
    @text = text
    if text.nil?
      @widget.visible = false
      return
    end
    ov = vma.gui.active_window && vma.gui.active_window[:overlay]
    return if ov.nil?
    if !ov.equal?(@parent)
      @parent&.remove_overlay(@widget)
      ov.add_overlay(@widget)
      @parent = ov
    end
    @widget.text = text
    @widget.visible = true
    GLib::Idle.add { place(b); false }
  end

  # Placed again for the cursor's current place (after a scroll)
  def replace
    return unless @widget.visible? && @buf
    GLib::Idle.add { place(@buf); false }
  end

  def place(b)
    @buf = b
    v = vma.gui.view
    return if v.nil? || !@widget.visible?
    x, y = v.pos_to_coord(b.pos)
    line_h = v.get_iter_location(v.buffer.get_iter_at(offset: b.pos)).height rescue 20
    @widget.margin_start = [x, 0].max
    @widget.margin_top = [y + line_h + 2, 0].max
  rescue StandardError => e
    debug "HptCommandHint#place: #{e.message}"
  end
end

# "HPT" in the status area while the current buffer hides its markup
def hpt_update_status(b = vma.buf)
  vma.gui&.set_status_indicator(:hpt, b&.hpt_hidden ? "HPT" : nil)
rescue StandardError => e
  debug "hpt_update_status: #{e.message}"
end

# C , t e on a ⟦sh:…⟧ button: a form with its label, command and directory
def hpt_edit_button(b = vma.buf)
  bt = b && hpt_button_at(b, b.pos)
  return message("No ⟦sh:…⟧ button under the cursor") if bt.nil? || bt[2] == "run"
  s, e, kind, body = bt
  info = hpt_parse_sh(body)
  params = { "title" => "Edit button",
             "inputs" => {
               "label" => { label: "Label", type: :entry, initial_text: info[:label] },
               "command" => { label: "Command", type: :entry, initial_text: info[:command] },
               "cwd" => { label: "Directory", type: :entry, initial_text: info[:cwd].to_s },
               "save" => { label: "Save", type: :button, default_focus: true },
             } }
  params[:callback] = proc { |ret| hpt_set_button(b, s, e, kind, ret["label"], ret["command"], ret["cwd"]) }
  PopupFormGenerator.new(params).run
end

# The link text for label, command and cwd (cwd= when there is one, and an
# empty cwd= when the command's last | part would read as a directory)
def hpt_button_link(kind, label, command, cwd)
  label = label.to_s.strip
  command = command.to_s.strip
  cwd = cwd.to_s.strip
  body = "#{label}|#{command}"
  if !cwd.empty?
    body += "|cwd=#{cwd}"
  elsif hpt_parse_sh(body)[:command] != (command.empty? ? label : command)
    body += "|cwd="
  end
  "⟦#{kind}:#{body}⟧"
end

def hpt_set_button(b, s, e, kind, label, command, cwd)
  old = b[s...e]
  new_link = hpt_button_link(kind, label, command, cwd)
  return if old == new_link
  b.add_change(ChangeSet.replace(s, old, new_link))
  b.view&.handle_deltas
end

def hpt_toggle_markup(b = vma.buf)
  return if b.nil?
  b.hpt_hidden = !b.hpt_hidden
  hpt_update_status(b)
  hpt_skip_hidden_marks(b)
  b.view&.set_cursor_pos(b.pos)
  hpt_remember_mode(b)
  message(b.hpt_hidden ? "Markup hidden (C , / shows it)" : "Markup shown")
end

# The hidden-markup mode of each file, as last toggled (C , /), so the file
# opens in it again: { real path => true/false } in hpt_hidden.json. A file
# that was never toggled follows cnf.hpt.hide_markup.
HPT_MODES_MAX = 1000

def hpt_modes_path
  get_data_path("hpt_hidden.json")
end

def hpt_modes
  $hpt_modes ||= begin
      h = JSON.parse(File.read(hpt_modes_path))
      h.is_a?(Hash) ? h : {}
    rescue StandardError
      {}
    end
end

def hpt_mode_key(b)
  return nil if b.nil? || b.fname.to_s.empty?
  File.realpath(b.fname) rescue File.expand_path(b.fname)
end

# true / false as remembered for b's file, nil: never toggled
def hpt_remembered_mode(b)
  k = hpt_mode_key(b)
  k && hpt_modes[k]
end

def hpt_remember_mode(b)
  k = hpt_mode_key(b)
  return if k.nil?
  h = hpt_modes
  h.delete(k) # most recent last, so the oldest go first
  h[k] = !!b.hpt_hidden
  h.shift while h.size > HPT_MODES_MAX
  File.write(hpt_modes_path, JSON.generate(h))
rescue SystemCallError => e
  debug "hpt modes not saved: #{e.message}"
end

# Buttons of b in pos range a..b (easy jump targets)
def hpt_button_positions(b, from, to)
  return [] unless b&.hpt_hidden
  out = []
  l0 = b.get_line_and_col_pos(from)[0]
  l1 = b.get_line_and_col_pos([to, b.size - 1].min)[0]
  (l0..l1).each do |l|
    s, e = b.hpt_line_range(l)
    hpt_line_info(b[s...e])[:buttons].each { |bs, _| out << s + bs }
  end
  out
end

# ── shift! in Insert mode: a picker for the markup characters ─────────────
# Labels of the shift! picker: home row first, as easy jump
HPT_PICK_KEYS = %w[a s d f g h j k l q w e r t y u i o p]

def hpt_insert_char_entries
  Array(cnf.hpt.insert_chars!).map(&:to_s).reject(&:empty?).first(HPT_PICK_KEYS.size)
end

def hpt_insert_picker_start
  entries = hpt_insert_char_entries
  return if entries.empty?
  $hpt_picker_entries = entries
  text = entries.each_with_index.map { |e, i| "#{HPT_PICK_KEYS[i]} #{e.delete("|")}" }.join("   ") + "   esc cancel"
  hpt_char_picker.show_text(text, vma.buf)
  vma.kbd.set_mode(:hptchars)
end

def hpt_insert_picker_pick(i)
  e = ($hpt_picker_entries || [])[i]
  hpt_char_picker.show_text(nil, nil)
  vma.kbd.to_previous_mode
  return if e.nil?
  b = vma.buf
  cur = e.index("|")
  txt = e.delete("|")
  at = b.pos
  b.insert_txt_at(txt, at)
  b.set_pos(at + (cur || txt.size))
end

def hpt_insert_picker_cancel
  hpt_char_picker.show_text(nil, nil)
  vma.kbd.to_previous_mode
end

def hpt_markup_init
  reg_act("style.markup.toggle", proc { hpt_toggle_markup }, "Hide/show the hyperplaintext markup (⦁ ╱ ❙ ◼ ⟦⟧) of this buffer")
  bindkey "C , /", "style.markup.toggle"
  reg_act("style.button.edit", proc { hpt_edit_button }, "Edit the label, command and directory of the ⟦sh:…⟧ button under the cursor")
  bindkey "C , t e", "style.button.edit"
  vma.kbd.add_mode("hptchars", :hptchars, :insert, name: "Insert char")
  reg_act("style.char.pick", proc { hpt_insert_picker_start }, "Pick a markup character (⟦ ⟧ ⦁ ╱ ❙ ◼) to insert (cnf.hpt.insert_chars)")
  reg_act("style.char.cancel", proc { hpt_insert_picker_cancel }, "Close the markup character picker")
  bindkey "I shift!", "style.char.pick"
  HPT_PICK_KEYS.each_with_index do |k, i|
    id = "style.char.pick_#{i + 1}"
    reg_act(id, proc { hpt_insert_picker_pick(i) }, "Insert markup character #{i + 1} of the picker")
    bindkey "hptchars #{k}", id
  end
  bindkey "hptchars esc || hptchars shift!", "style.char.cancel"
  # A hyperplaintext file opens in its remembered mode (hpt_remember_mode),
  # or with the markup hidden if cnf.hpt.hide_markup
  vma.hook.register(:view_content_set, proc { |v|
    b = v.bufo
    if b && !b.read_only && b.lang == "hyperplaintext" && b.hpt_hidden.nil?
      on = hpt_remembered_mode(b)
      on = cnf.hpt.hide_markup? if on.nil?
      if on
        GLib::Idle.add {
          if b.lang == "hyperplaintext" && b.hpt_hidden.nil?
            b.hpt_hidden = true
            hpt_update_status(b) if b.equal?(vma.buf) # (Buffer < String: == compares text)
          end
          false
        }
      end
    end
  })
end
end # module Vimamsa
