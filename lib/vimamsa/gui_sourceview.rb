
module Vimamsa
# class VSourceView < Gtk::TextView
class VSourceView < GtkSource::View
  attr_accessor :bufo, :autocp_active

  # Link / file under the last right-click. Class-wide: the app.ctx_* actions
  # are registered once, by the first view, but serve the menus of all views.
  @@context_link = nil
  @@context_file = nil

  # def initialize(title = nil,bufo=nil)
  def initialize(title, bufo)
    # super(:toplevel)
    @highlight_matching_brackets = true
    @idle_func_running = false
    super()
    @bufo = bufo #object of Buffer class (buffer.rb)
    debug "vsource init"
    @last_keyval = nil
    @last_event = [nil, nil]
    @removed_controllers = []
    self.highlight_current_line = true

    @tt = nil
    @applying_delta = false
    @last_key_press_text = nil
    autocp_init

    # Mainly after page-up or page-down

    signal_connect("move-cursor") do |widget, event|
      # if event.name == "GTK_MOVEMENT_PAGES" and (vma.actions.last_action == "page_up" or vma.actions.last_action == "page_down")
      # handle_scrolling()
      # end

      # handle_scrolling()
      # curpos = buffer.cursor_position
      # debug "MOVE CURSOR (sig): #{curpos}"

      # run_as_idle proc {
      # curpos = buffer.cursor_position
      # debug "MOVE CURSOR (sig2): #{curpos}"
      # }

      false
    end

    signal_connect("notify::vadjustment") { watch_vadjustment }

    return

    signal_connect "button-release-event" do |widget, event|
      vma.buf.set_pos(buffer.cursor_position)
      false
    end
    @curpos_mark = nil
  end

  # Rows of empty space below the last line, so the end of the file can be
  # scrolled up from the bottom edge of the view.
  SCROLL_PAST_END_ROWS = 2

  # Height of one text row in pixels for the configured editor font.
  def font_row_height
    fd = Pango::FontDescription.new("#{get(cnf.font.family)} #{get(cnf.font.size)}")
    m = pango_context.get_metrics(fd)
    ((m.ascent + m.descent).to_f / Pango::SCALE).ceil
  rescue StandardError => e
    debug "font_row_height failed: #{e}"
    (get(cnf.font.size) * 96.0 / 72 * 1.2).ceil
  end

  # Set bottom_margin to SCROLL_PAST_END_ROWS rows. Call after a font change.
  def update_bottom_margin
    self.bottom_margin = SCROLL_PAST_END_ROWS * font_row_height
  end

  # GTK bug: when the view moves into a new ScrolledWindow (a fresh adjustment
  # at 0) and the text fits in the page, GtkTextView clamps its offset to 0
  # but sets the adjustment only if the value changed, so its own y offset
  # stays stale and the text is drawn scrolled off (a blank view). The
  # bottom margin made this happen more often. Re-emitting value-changed
  # makes the view take the adjustment's value.
  def watch_vadjustment
    adj = vadjustment
    return if adj.nil? || adj.equal?(@watched_vadj)
    @watched_vadj = adj
    adj.signal_connect("changed") do |a|
      if visible_rect.y != a.value.round
        GLib::Idle.add do
          a.signal_emit("value-changed") if a.equal?(vadjustment) && visible_rect.y != a.value.round
          false
        end
      end
    end
  end

  # Replace each character of every «word with * so the GTK buffer never
  # exposes the real content. Length is preserved → buffer offsets stay valid.
  def mask_for_display(str)
    str.gsub(/(?<=«)\S+/) { |w| "*" * w.length }
  end

  def set_content(str)
    @applying_delta = true
    if @bufo&.lang == "hyperplaintext"
      self.buffer.set_text(mask_for_display(str))
    else
      self.buffer.set_text(str)
    end
    @applying_delta = false
    $hook&.call(:view_content_set, self)
  end

  # Sync the GTK buffer to mask_for_display(@bufo.to_s).
  # Handles both directions:
  #   - masks unmasked «word regions (e.g. after typing a new «)
  #   - unmasks orphaned *** spans left behind when « is deleted
  def remask_gtk_buffer
    return unless @bufo&.lang == "hyperplaintext"
    ruby_text = @bufo.to_s
    expected  = mask_for_display(ruby_text)
    gtk_text  = buffer.text
    return if expected == gtk_text
    return if expected.length != gtk_text.length  # sanity check

    # Find the smallest enclosing differing range and fix it in one edit.
    i = 0
    i += 1 while i < expected.length && expected[i] == gtk_text[i]
    j = expected.length - 1
    j -= 1 while j >= i && expected[j] == gtk_text[j]

    @applying_delta = true
    s_iter = buffer.get_iter_at(:offset => i)
    e_iter = buffer.get_iter_at(:offset => j + 1)
    buffer.delete(s_iter, e_iter)
    buffer.insert(buffer.get_iter_at(:offset => i), expected[i..j])
    @applying_delta = false
  end

  # Returns [word, word_start, word_end] if +pos+ (Ruby-buffer offset) is
  # inside a «word region, nil otherwise.
  def masked_word_at_cursor(pos)
    text = @bufo.to_s
    return nil unless text.include?("«")
    text.scan(/«(\S+)/) do
      word       = $1
      word_start = $~.begin(0) + 1   # first char after «
      word_end   = word_start + word.length
      return [word, word_start, word_end] if pos >= word_start && pos <= word_end
    end
    nil
  end

  # Replace the masked (***) span with the real word from the Ruby buffer.
  def unmask_gtk_region(word, word_start, word_end)
    @applying_delta = true
    s_iter = buffer.get_iter_at(:offset => word_start)
    e_iter = buffer.get_iter_at(:offset => word_end)
    buffer.delete(s_iter, e_iter)
    buffer.insert(buffer.get_iter_at(:offset => word_start), word)
    @applying_delta = false
  end

  # When in insert mode with cursor on a «word, expose the real text in the GTK
  # buffer so the user can see/edit it. Re-mask when cursor leaves or mode changes.
  def update_cursor_unmask
    return unless @bufo&.lang == "hyperplaintext"
    ctype = vma.kbd.get_cursor_type
    pos   = @bufo.pos

    if ctype == :insert
      result = masked_word_at_cursor(pos)
      if result
        word, word_start, word_end = result
        return if @unmasked_range == [word_start, word_end]  # already showing this word
        remask_gtk_buffer if @unmasked_range                 # re-mask previous region
        unmask_gtk_region(word, word_start, word_end)
        @unmasked_range = [word_start, word_end]
        return
      end
    end

    # Not insert mode, or cursor is not over a masked word — ensure everything masked
    if @unmasked_range
      @unmasked_range = nil
      remask_gtk_buffer
    end
  end

  def gutter_width()
    winwidth = width
    view_width = visible_rect.width
    gutter_width = winwidth - view_width
  end

  def check_controllers
    clist = self.observe_controllers
    to_remove = []
    (0..(clist.n_items - 1)).each { |x|
      ctr = clist.get_item(x)
      # Sometimes a GestureClick EventController appears from somewhere
      # not initiated from this file.

      # TODO: Check which of these are needed:
      # puts ctr.class
      # Gtk::DropTarget
      # Gtk::EventControllerFocus
      # Gtk::EventControllerKey
      # Gtk::EventControllerMotion
      # Gtk::EventControllerScroll
      # Gtk::GestureClick
      # Gtk::GestureDrag
      # Gtk::ShortcutController

      if ![@click, @dt].include?(ctr) and [Gtk::DropControllerMotion, Gtk::DropTarget, Gtk::GestureDrag, Gtk::GestureClick, Gtk::EventControllerKey].include?(ctr.class)
        to_remove << ctr
      end
    }
    if to_remove.size > 0
      to_remove.each { |x|
        # To avoid GC. https://github.com/ruby-gnome/ruby-gnome/issues/15790
        # Global, not per view: GtkTextView keeps a pointer to its drag
        # gesture, and GTK 4.24's gtk_text_view_dispose uses it. Kept with the
        # view, a closed buffer's view and its gestures become garbage
        # together and may be freed gesture first: a segfault in
        # gtk_gesture_is_active. A few small objects per closed buffer.
        $removed_controllers << x
        self.remove_controller(x)
      }
    end
  end

  def focus_out()
    set_cursor_color(:inactive)

    # This does not seem to work: (TODO:why?)
    # self.cursor_visible = false
  end

  def focus_in()
    set_cursor_color(@ctype)
    self.cursor_visible = false
    self.cursor_visible = true
    self.grab_focus
  end

  def register_signals()
    check_controllers

    # TODO: accept GLib::Type::STRING also?
    @dt = Gtk::DropTarget.new(GLib::Type["GFile"], [Gdk::DragAction::COPY, Gdk::DragAction::MOVE])
    # GLib::Type::INVALID

    self.add_controller(@dt)
    @dt.signal_connect "drop" do |obj, v, x, y|
      if v.value.gtype == GLib::Type["GLocalFile"]
        uri = v.value.uri
      elsif v.value.class == String
        uri = v.value.gsub(/\r\n$/, "")
      end
      debug "dt,drop #{v.value},#{x},#{y}", 2
      fp = uri_to_path(uri)
      buf.handle_drag_and_drop(fp) if !fp.nil?
      true
    end

    @dt.signal_connect "enter" do |gesture, x, y, z, m|
      debug "dt,enter", 2
      Gdk::DragAction::COPY
    end

    @dt.signal_connect "motion" do |obj, x, y|
      debug "dt,move", 2

      Gdk::DragAction::COPY
    end

    # dc = Gtk::DropControllerMotion.new
    # self.add_controller(dc)
    # dc.signal_connect "enter" do |gesture, x, y|
    # debug "enter", 2
    # debug [x, y]
    # # Ripl.start :binding => binding
    # true
    # end

    # dc.signal_connect "motion" do |gesture, x, y|
    # debug "move", 2
    # debug [x, y]
    # true
    # end

    # Implement mouse selections using @cnt_mo and @cnt_drag
    @cnt_mo = Gtk::EventControllerMotion.new
    self.add_controller(@cnt_mo)
    @cnt_mo.signal_connect "motion" do |gesture, x, y|
      next if DemoPlayer.blocks_input?
      if !@range_start.nil? and !x.nil? and !y.nil? and buf.visual_mode?
        i = coord_to_iter(x, y, true)
        @bufo.set_pos(i) if !i.nil? and @last_iter != i
        @last_iter = i
      end
    end

    @last_coord = nil
    @cnt_drag = Gtk::GestureDrag.new
    self.add_controller(@cnt_drag)
    @cnt_drag.signal_connect "drag-begin" do |gesture, x, y|
      # A playing demo: no mouse selections (see "pressed")
      @demo_blocked = DemoPlayer.blocks_input?
      next if @demo_blocked
      debug "drag-begin", 2
      @drag_start_x = x
      @drag_start_y = y
      # Pressed inside the selection: drag-end moves it (see "pressed")
      if @move_sel
        set_cursor_from_name("grabbing")
        next
      end
      i = coord_to_iter(x, y, true)
      pp i
      @range_start = i
      @drag_start_x = x
      @drag_start_y = y
      buf.start_selection
    end

    @cnt_drag.signal_connect "drag-update" do |gesture, offset_x, offset_y|
      next if @demo_blocked
      if @move_sel
        t = drop_pos(@drag_start_x + offset_x, @drag_start_y + offset_y)
        # Dropping inside (or right after) the selection would not move it
        no_op = t.nil? || (t >= @move_sel.begin && t <= @move_sel.end + 1)
        show_drop_marker(no_op ? nil : t)
        next
      end
      next unless @range_start
      cur_x = @drag_start_x + offset_x
      cur_y = @drag_start_y + offset_y
      debug "drag-update 2 #{cur_x} #{cur_y}"
      i = coord_to_iter(cur_x, cur_y, true)
      @bufo.set_pos(i) if !i.nil? and @last_iter != i
      if !i.nil? and (@range_start - i).abs >= 2
      vma.kbd.set_mode(:visual)
      end
      @last_iter = i
    end

    @cnt_drag.signal_connect "drag-end" do |gesture, offsetx, offsety|
      debug "drag-end", 2
      next if @demo_blocked
      if @move_sel
        r = @move_sel
        @move_sel = nil
        set_cursor_from_name("text")
        show_drop_marker(nil)
        if offsetx.abs < 5 and offsety.abs < 5
          # Just a click inside the selection: clear it like any other click
          @bufo.end_visual_mode
          i = coord_to_iter(@drag_start_x, @drag_start_y, true)
          @bufo.set_pos(i) if !i.nil?
        else
          target = drop_pos(@drag_start_x + offsetx, @drag_start_y + offsety)
          # Dropping ends the selection, whether or not the text moved
          @bufo.end_visual_mode || @bufo.end_selection
          @bufo.move_text(r, target)
        end
        handle_deltas
        next
      end
      if offsetx.abs < 5 and offsety.abs < 5
        debug "Not enough drag", 2
        buf.end_selection
        # elsif !buf.visual_mode? and vma.kbd.get_scope != :editor
      elsif vma.kbd.get_scope != :editor
        # Can't transition from editor wide mode to buffer specific mode
        vma.kbd.set_mode(:visual)
      else # The normal case
      end
      @range_start = nil
    end

    click = Gtk::GestureClick.new
    click.set_propagation_phase(Gtk::PropagationPhase::CAPTURE)
    self.add_controller(click)
    # Detect mouse click
    @click = click

    @range_start = nil

    # Handle right click
    rightclick = Gtk::GestureClick.new
    rightclick.button = 3
    self.add_controller(rightclick)
    rightclick.signal_connect "pressed" do |gesture, n_press, x, y, z|
      next true if DemoPlayer.blocks_input?
      puts "SourceView, GestureClick rightclick released button=#{gesture.button} x=#{x} y=#{y}"
      if gesture.button == 3
        show_context_menu(x, y)
        next true
      end
    end

    click.signal_connect "pressed" do |gesture, n_press, x, y, z|
      debug "SourceView, GestureClick released x=#{x} y=#{y}"
      # A playing demo: a click would move the cursor under it (demo_player.rb)
      if DemoPlayer.blocks_input?
        DemoPlayer.input_blocked
        next true
      end
      vma.gui.instance_variable_set(:@kbd_passthrough, false)

      xloc = (x - gutter_width).to_i
      yloc = (y + visible_rect.y).to_i
      debug "xloc=#{xloc} yloc=#{yloc}"

      i = coord_to_iter(xloc, yloc)

      # Pressing inside the selection grabs it for a drag-and-drop move
      # (cnf.mouse.drag_selection). The selection stays until drag-end.
      @move_sel = nil
      if cnf.mouse.drag_selection? and n_press == 1 and !i.nil? and
         vma.gui.current_view == self and @bufo.visual_mode? and
         @bufo.get_visual_mode_range.include?(i)
        @move_sel = @bufo.get_visual_mode_range
        next true
      end

      if buf.visual_mode?
        buf.end_visual_mode
      end
      # @range_start = i

      # This needs to happen after xloc calculation, otherwise xloc gets a wrong value (around 200 bigger)
      if vma.gui.current_view != self
        vma.gui.set_current_view(self)
      end

      @bufo.set_pos(i) if !i.nil?
      # A key action does this after each key (hidden-markup mode)
      hpt_cursor_moved(@bufo)
      if n_press == 2
        #TODO: refactor to have one function for all line actions
        # Same as Enter (Buffer#handle_line_action): the buffer's own line
        # handler first. Ack's select_line takes the line number, so it is
        # only reachable that way.
        m = @bufo.module
        if [Proc, Method].include?(@bufo.line_action_handler.class)
          @bufo.line_action_handler.call(@bufo.lpos)
        elsif m&.respond_to?(:select_line) && m.method(:select_line).arity == 0
          m.select_line
        else
          @bufo.cur_nonwhitespace_word_action()
        end
      end
      true
    end

    click.signal_connect "released" do |gesture, n_press, x, y, z|
      debug "SourceView, GestureClick released x=#{x} y=#{y} button=#{gesture.button}"
      next true if DemoPlayer.blocks_input?
      next true if @move_sel # drag-end handles it

      xloc = (x - gutter_width).to_i
      yloc = (y + visible_rect.y).to_i
      debug "xloc=#{xloc} yloc=#{yloc}"

      # This needs to happen after xloc calculation, otherwise xloc gets a wrong value (around 200 bigger)
      if vma.gui.current_view != self
        vma.gui.set_current_view(self)
      end

      i = coord_to_iter(xloc, yloc)

      # if i != @range_start
      # debug "RANGE #{[@range_start, i]}", 2
      # end

      @bufo.set_pos(i) if !i.nil?
      # @range_start = nil
      true
    end

  end

  # Must be called after set_buffer(buf) so the signal connects to the live buffer,
  # not the temporary internal one created by super().
  def register_buffer_signals
    # Catch Wayland IM text commits (e.g. AltGr+q → ä).
    # On Wayland the compositor feeds composed characters directly into the
    # GtkTextBuffer via the text-input protocol, bypassing key events entirely.
    # Our key handler never sees a key_press for these characters, so they are
    # routed into the key binding tree here instead — what a character does is
    # then up to the bindings ("I <char>" inserts, "C r <char>" replaces), not
    # to this handler.
    buffer.signal_connect("insert-text") do |_buf, _iter, text, _len|
      unless @applying_delta || @bufo.nil?
        # Cancel the insertion before it happens: the Ruby buffer is the source
        # of truth, and letting the text land here first would put it on screen
        # in the wrong place (or in the wrong mode) until a delete took it back
        # out. Stopping the emission keeps the default handler from running, so
        # nothing is ever inserted and nothing has to be undone.
        _buf.signal_emit_stop("insert-text")
        # A printable key arrives twice: as a key event AND as this IM commit.
        # The key event already went to the key binding tree, so only a commit
        # with no matching key press (AltGr, dead keys, compose) still needs to
        # be fed in. Consume the record either way — the next keystroke, even a
        # repeat of the same character, gets its own.
        im_keys = (@last_key_press_text == text) ? nil : text
        @last_key_press_text = nil
        # The binding that handles the character ("I <char>", "C r <char>", ...)
        # puts it in through the normal delta path.
        dispatch_im_text_as_keys(im_keys) if im_keys
      end
      false
    end
  end

  # Hand IM-committed text to the key binding tree as if it had arrived as key
  # presses. Deferred to an idle because we are inside the "insert-text"
  # emission, whose emitter still holds iterators into the buffer that the
  # action is free to mutate. Whatever the action queued is flushed afterwards,
  # the same way handle_key_event flushes after a real key press.
  def dispatch_im_text_as_keys(text)
    GLib::Idle.add(proc {
      text.each_char { |c| vma.kbd.match_key_conf(c, nil, :key_press) }
      handle_deltas
      false
    })
  end

  # Insertion point (char boundary nearest to widget coords x, y) for dropping
  # dragged text: past the middle of a char means after it.
  def drop_pos(x, y)
    bx = (x - gutter_width).to_i
    by = (y + visible_rect.y).to_i
    iter, trailing = get_iter_at_position(bx, by)
    if iter.nil? # Not over text (e.g. right of a line's end): end of that line
      ls = coord_to_iter(x, y, true)
      return nil if ls.nil?
      return bx > 0 ? (@bufo.index("\n", ls) || ls) : ls
    end
    # Not past a line's "\n": that would drop onto the start of the next line
    return iter.offset if @bufo[iter.offset] == "\n"
    return iter.offset + trailing.to_i
  end

  # Thin bar showing where dragged text would land; pos nil hides it.
  attr_reader :drop_marker_pos
  def show_drop_marker(pos)
    @drop_marker_pos = pos
    if pos.nil?
      @drop_marker.visible = false if @drop_marker
      return
    end
    rect = get_iter_location(buffer.get_iter_at(:offset => pos))
    if @drop_marker.nil?
      @drop_marker = Gtk::Box.new(:horizontal, 0)
      @drop_marker.can_target = false # never steal the pointer from the view
      prov = Gtk::CssProvider.new
      bg = $confh[:mode][:command][:cursor][:background] rescue nil
      prov.load(data: "box { background-color: #{bg || "#05c5a0"}; }")
      @drop_marker.style_context.add_provider(prov, Gtk::StyleProvider::PRIORITY_APPLICATION)
      add_overlay(@drop_marker, rect.x, rect.y)
    else
      move_overlay(@drop_marker, rect.x, rect.y)
    end
    @drop_marker.set_size_request(2, rect.height)
    @drop_marker.visible = true
  end

  def coord_to_iter(xloc, yloc, transform_coord = false)
    if transform_coord
      xloc = (xloc - gutter_width).to_i
      yloc = (yloc + visible_rect.y).to_i
    end

    # Try to get exact character position
    i = get_iter_at_location(xloc, yloc)

    # If doesn't work, at least get the start of correct line
    # TODO: sometimes end of line is better choice
    if i.nil?
      r = get_line_at_y(yloc)
      i = r[0] if !r.nil?
    end

    return i.offset if !i.nil?
    return nil
  end

  def handle_scrolling()
    return # TODO
    # curpos = buffer.cursor_position
    # debug "MOVE CURSOR: #{curpos}"
    return nil if vma.gui.nil?
    return nil if @bufo.nil?
    vma.gui.run_after_scrolling proc {
      debug "START UPDATE POS AFTER SCROLLING", 2
      bc = window_to_buffer_coords(Gtk::TextWindowType::WIDGET, gutter_width + 2, 60)
      if !bc.nil?
        i = coord_to_iter(bc[0], bc[1])
        if !i.nil?
          @bufo.set_pos(i)
        end
      end
      $update_cursor = false
    }
  end

  # Buffer offset of the line at the top of the visible area
  def top_visible_pos
    r = get_line_at_y(visible_rect.y)
    return nil if r.nil? || r[0].nil?
    r[0].offset
  end

  # Number of (logical) lines that fit in the visible area
  def visible_line_count
    vr = visible_rect
    a = get_line_at_y(vr.y)
    b = get_line_at_y(vr.y + vr.height - 1)
    return nil if a.nil? || b.nil? || a[0].nil? || b[0].nil?
    b[0].line - a[0].line
  end

  # Scroll so that the line containing pos is at the top of the view
  def scroll_to_top_pos(pos)
    itr = buffer.get_iter_at(:offset => pos)
    @top_mark ||= buffer.create_mark("top", itr, true)
    buffer.move_mark(@top_mark, itr)
    scroll_to_mark(@top_mark, 0.0, true, 0.0, 0.0)
  end

  def set_cursor_to_top
    debug "set_cursor_to_top", 2
    bc = window_to_buffer_coords(Gtk::TextWindowType::WIDGET, gutter_width + 2, 60)
    if !bc.nil?
      i = coord_to_iter(bc[0], bc[1])
      if !i.nil?
        @bufo.set_pos(i)
        set_cursor_pos(i)
      end
    end
  end

  # def handle_key_event(event, sig)
  def handle_key_event(keyval, keyname, sig)
    if $update_cursor
      handle_scrolling
    end
    debug $view.visible_rect.inspect

    debug "key event" + [keyval, @last_keyval, keyname, sig].to_s
    # debug event

    # The editor's name for the key (key_names.rb, shared with forms)
    key_str = gui_key_name(keyval, keyname)
    keyname = GUI_KEYVAL_NAMES[keyval] || keyname
    
    # if keyname == "\u0000"
      # puts "FOOOO 0000"
      # return false
      # keyname= ""
    # end
   

    keynfo = { :key_str => key_str, :key_name => keyname, :keyval => keyval }
    debug keynfo.inspect
    # vma.kbd.match_key_conf(key_str, nil, :key_press)
    # debug "key_str=#{key_str} key_"

    if key_str != "" # or prefixed_key_str != ""
      if sig == :key_release and keyval == @last_keyval
        vma.kbd.match_key_conf(key_str + "!", nil, :key_release)
        @last_event = [keynfo, :key_release]
      elsif sig == :key_press
        # Remember a printable key so the IM commit that echoes it (see
        # register_buffer_signals) is not fed to the bindings a second time.
        @last_key_press_text = key_str.size == 1 ? key_str.dup : nil
        vma.kbd.match_key_conf(key_str, nil, :key_press)
        @last_event = [keynfo, key_str, :key_press]
      end
    end
    @last_keyval = keyval

    handle_deltas

    # set_focus(5)
    # false

    draw_cursor #TODO: only when needed
  end

  def pos_to_coord(i)
    b = buffer
    iter = b.get_iter_at(:offset => i)
    iterxy = get_iter_location(iter)
    winw = width

    view_width = visible_rect.width
    gutter_width = winw - view_width

    x = iterxy.x + gutter_width
    y = iterxy.y

    # buffer_to_window_coords(Gtk::TextWindowType::TEXT, iterxy.x, iterxy.y).inspect
    # debug buffer_to_window_coords(Gtk::TextWindowType::TEXT, x, y).inspect
    (x, y) = buffer_to_window_coords(Gtk::TextWindowType::TEXT, x, y)

    return [x, y]
  end

  # scroll: false places the cursor without scrolling to it (the caller
  # positions the view itself, e.g. Buffer#revert_by_diff).
  def handle_deltas(scroll: true)
    any_change = false
    touched = nil # [first, last] offsets the changes touched (hidden-markup mode)
    # The queue holds the changesets the Buffer applied, in order. Each one is
    # a single user action for GTK.
    while cs = @bufo.deltas.shift
      any_change = true
      buffer.begin_user_action
      cs.each_edit do |pos, removed, inserted|
        e = pos + inserted.size
        touched = touched ? [[touched[0], pos].min, [touched[1], e].max] : [pos, e]
        if !removed.empty?
          startiter = buffer.get_iter_at(:offset => pos)
          enditer = buffer.get_iter_at(:offset => pos + removed.size)
          buffer.delete(startiter, enditer)
        end
        if !inserted.empty?
          @applying_delta = true
          startiter = buffer.get_iter_at(:offset => pos)
          buffer.insert(startiter, inserted)
          @applying_delta = false
        end
      end
      buffer.end_user_action
    end
    if any_change
      @bufo.hpt_retag(touched[0], touched[1]) if @bufo.hpt_hidden && touched
      remask_gtk_buffer
      #TODO: only when necessary
      self.set_cursor_pos(@bufo.pos, scroll: scroll)
      $hook&.call(:view_text_changed, self)
    end

  end

  # A child widget in place of the char at offset (hidden-markup buttons): the
  # GTK buffer keeps its length, so its offsets stay the Buffer's. The block
  # gets the anchor and returns the widget.
  def replace_char_with_anchor(offset)
    @applying_delta = true
    vb = buffer
    vb.delete(vb.get_iter_at(offset: offset), vb.get_iter_at(offset: offset + 1))
    anchor = vb.create_child_anchor(vb.get_iter_at(offset: offset))
    w = yield anchor
    add_child_at_anchor(w, anchor) if w
    anchor
  ensure
    @applying_delta = false
  end

  # The char ch back in place of the anchor at offset
  def restore_anchor_char(offset, ch)
    @applying_delta = true
    vb = buffer
    vb.delete(vb.get_iter_at(offset: offset), vb.get_iter_at(offset: offset + 1))
    vb.insert(vb.get_iter_at(offset: offset), ch)
  ensure
    @applying_delta = false
  end

  def set_cursor_pos(pos, scroll: true)
    itr = buffer.get_iter_at(:offset => pos)
    itr2 = buffer.get_iter_at(:offset => pos + 1)
    buffer.place_cursor(itr)

    within_margin = 0.075 #margin as a [0.0,0.5) fraction of screen size
    use_align = false
    xalign = 0.5 #0.0=top 1.0=bottom, 0.5=center
    yalign = 0.5

    if @curpos_mark.nil?
      @curpos_mark = buffer.create_mark("cursor", itr, false)
    else
      buffer.move_mark(@curpos_mark, itr)
    end
    return true if !scroll
    scroll_to_mark(@curpos_mark, within_margin, use_align, xalign, yalign)
    $idle_scroll_to_mark = true
    ensure_cursor_visible

    # draw_cursor

    return true
  end

  def cursor_visible_idle_func
    # return false
    debug "cursor_visible_idle_func"
    # From https://picheta.me/articles/2013/08/gtk-plus--a-method-to-guarantee-scrolling.html

    # This is not the current buffer
    return false if vma.gui.view != self

    sleep(0.01)
    # intr = iterxy.intersect(vr)
    if is_cursor_visible == false
      # set_cursor_pos(buffer.cursor_position)

      itr = buffer.get_iter_at(:offset => buffer.cursor_position)

      within_margin = 0.075 #margin as a [0.0,0.5) fraction of screen size
      use_align = false
      xalign = 0.5 #0.0=top 1.0=bottom, 0.5=center
      yalign = 0.5

      scroll_to_iter(itr, within_margin, use_align, xalign, yalign)

      return true # Call this func again
    else
      @idle_func_running = false
      return false # Don't call this idle func again
    end
  end

  def is_cursor_visible
    vr = visible_rect
    iter = buffer.get_iter_at(:offset => buffer.cursor_position)
    iterxy = get_iter_location(iter)
    iterxy.width = 1 if iterxy.width == 0
    iterxy.height = 1 if iterxy.height == 0

    intr = iterxy.intersect(vr)
    if intr.nil?
      debug iterxy.inspect
      debug vr.inspect
      return false
    else
      return true
    end
  end

  def ensure_cursor_visible
    # return
    debug "@idle_func_running=#{@idle_func_running}"
    return if @idle_func_running
    if is_cursor_visible == false
      @idle_func_running = true
      debug "Starting idle func"
      GLib::Idle.add(proc { cursor_visible_idle_func })
    end
  end

  def after_action
    iterate_gui_main_loop
    handle_deltas
    iterate_gui_main_loop
    draw_cursor
    iterate_gui_main_loop
  end

  def set_cursor_color(ctype)
    if @ctype != ctype
      bg = $confh[:mode][ctype][:cursor][:background]
      bg = "#000000" if ctype == :insert && vma.gui.scheme_is_light
      if bg.class == String
        if !@cursor_prov.nil?
          self.style_context.remove_provider(@cursor_prov)
        end
        prov = Gtk::CssProvider.new
        # prov.load(data: ".view text selection { background-color: #{bg}; color: #ffffff; }")
        prov.load(data: ".view text selection { background-color: #{bg}; color: #{theme_color(:selection_fg)}; } .view { caret-color: #{bg};  }")
        self.style_context.add_provider(prov)
        @cursor_prov = prov
      end
      @ctype = ctype
    end
  end

  def draw_cursor
    sv = vma.gui.active_window[:sw].child
    return if sv.nil?
    if sv != self # if we are not the current buffer
      sv.draw_cursor
      return
    end

    mode = vma.kbd.get_mode
    ctype = vma.kbd.get_cursor_type
    ctype = :visual if @bufo.selection_active?

    if [:command, :replace, :browse].include?(ctype)
      set_cursor_color(ctype)

      if !self.overwrite?
        self.overwrite = true

        # (Via trial and error) This combination is needed to make cursor visible:
        # TODO: determine why "self.cursor_visible = true" is not enough
        self.cursor_visible = false
        self.cursor_visible = true
      end
    elsif ctype == :visual
      set_cursor_color(ctype)
      # debug "VISUAL MODE"
      (_start, _end) = @bufo.get_visual_mode_range2
      # debug "#{_start}, #{_end}"
      itr = buffer.get_iter_at(:offset => _start)
      itr2 = buffer.get_iter_at(:offset => _end + 1)
      # Pango-CRITICAL **: pango_layout_get_cursor_pos: assertion 'index >= 0 && index <= layout->length' failed
      buffer.select_range(itr, itr2)
    elsif ctype == :insert
      set_cursor_color(ctype)
      self.overwrite = false
      debug "INSERT MODE"
    end

    if [:insert, :command, :replace, :browse].include?(ctype)
      # Place cursor where it already is
      # Without this hack, the cursor doesn't always get drawn
      pos = @bufo.pos
      itr = buffer.get_iter_at(:offset => pos)
      buffer.place_cursor(itr)
    end

    # Sometimes we lose focus and the cursor vanishes because of that
    # TODO: determine why&when
    # Not when an entry widget (e.g. the ":" command line) has focus on purpose,
    # nor while keys pass through to another widget (a terminal in interactive mode).
    if !self.has_focus? and !vma.gui.entry_focused? and !vma.gui.kbd_passthrough?
      self.grab_focus
      self.cursor_visible = false
      self.cursor_visible = true
    end

    update_cursor_unmask
  end #end draw_cursor

  CONTEXT_MENU_ITEMS = [
    ["Paste", "edit.paste.after"],
    ["Previous buffer", "buf.history.prev"],
  ]

  CONTEXT_MENU_ITEMS_SELECTION = [
    ["Copy", "sel.copy"],
    ["Cut", "sel.cut"],
    ["Delete selection", "sel.delete"],
    ["Join lines", "sel.join"],
    ["Sort lines", "sel.convert.sortlines"],
  ]

  def init_context_menu
    all_items = CONTEXT_MENU_ITEMS + CONTEXT_MENU_ITEMS_SELECTION
    all_items.each do |label, action_id|
      actkey = "ctx_#{action_id}"
      unless vma.gui.app.lookup_action(actkey)
        act = Gio::SimpleAction.new(actkey)
        vma.gui.app.add_action(act)
        act.signal_connect("activate") do
          call_action(action_id)
          after_action
        end
      end
    end

    unless vma.gui.app.lookup_action("ctx_lsp_jump_to_definition")
      act = Gio::SimpleAction.new("ctx_lsp_jump_to_definition")
      vma.gui.app.add_action(act)
      act.signal_connect("activate") do
        call_action("lsp.definition")
        after_action
      end
    end

    unless vma.gui.app.lookup_action("ctx_open_link")
      act = Gio::SimpleAction.new("ctx_open_link")
      vma.gui.app.add_action(act)
      act.signal_connect("activate") do
        next unless @@context_link
        if is_url(@@context_link)
          open_url(@@context_link)
        elsif m = @@context_link.match(/⟦help:(.*)⟧/)
          vma.buf.handle_word([m[1], :help])
        elsif m = @@context_link.match(/⟦run:(.*)⟧/)
          vma.buf.handle_word([m[1], :run])
        else
          fn = hpt_check_cur_word(@@context_link)
          open_new_file(fn) if fn
        end
      end
    end

    unless vma.gui.app.lookup_action("ctx_open_file")
      act = Gio::SimpleAction.new("ctx_open_file")
      vma.gui.app.add_action(act)
      act.signal_connect("activate") do
        open_new_file(@@context_file) if @@context_file
      end
    end

    unless vma.gui.app.lookup_action("ctx_open_file_external")
      act = Gio::SimpleAction.new("ctx_open_file_external")
      vma.gui.app.add_action(act)
      act.signal_connect("activate") do
        open_with_default_program(@@context_file) if @@context_file
      end
    end

    @context_menu = Gtk::PopoverMenu.new
    @context_menu.set_parent(self)
    @context_menu.has_arrow = false
  end

  def link_at(x, y)
    bx, by = window_to_buffer_coords(:widget, x.to_i, y.to_i)
    iter = get_iter_at_location(bx, by)
    return nil unless iter
    # ⟦run:…⟧ / ⟦help:…⟧ links may have spaces in them
    link = hpt_link_at(@bufo, iter.offset)
    return link if link
    word, _range = @bufo.get_word_in_pos(iter.offset, boundary: :space)
    return nil unless word
    return word if is_url(word)
    return word if word.match?(/⟦.+⟧/)
    nil
  end

  def file_at(x, y)
    bx, by = window_to_buffer_coords(:widget, x.to_i, y.to_i)
    iter = get_iter_at_location(bx, by)
    return nil unless iter
    @bufo.file_path_at(iter.offset)
  end

  def show_context_menu(x, y)
    init_context_menu if @context_menu.nil?

    # Move the text cursor to the right-click position so that cursor-dependent
    # actions (e.g. Jump to Definition) operate on the clicked symbol.
    # Skip if there is an active selection — the user may be right-clicking
    # inside it to copy/paste, and moving the cursor would clear it.
    unless @bufo.selection_active?
      bx, by = window_to_buffer_coords(:widget, x.to_i, y.to_i)
      iter   = get_iter_at_location(bx, by)
      @bufo.set_pos(iter.offset) if iter
    end

    menu = Gio::Menu.new
    @@context_link = link_at(x, y)
    menu.append("Open link", "app.ctx_open_link") if @@context_link
    # Clicked text names an existing file (e.g. "report.pdf")
    @@context_file = @@context_link ? nil : file_at(x, y)
    if @@context_file
      menu.append("Open file", "app.ctx_open_file") if file_is_text_file(@@context_file)
      menu.append("Open file (external)", "app.ctx_open_file_external")
    end
    menu.append("Jump to Definition", "app.ctx_lsp_jump_to_definition") if @bufo.lsp
    CONTEXT_MENU_ITEMS.each { |label, action_id| menu.append(label, "app.ctx_#{action_id}") }
    if @bufo.selection_active?
      CONTEXT_MENU_ITEMS_SELECTION.each { |label, action_id| menu.append(label, "app.ctx_#{action_id}") }
    end
    @context_menu.set_menu_model(menu)
    @context_menu.set_pointing_to(Gdk::Rectangle.new(x.to_i, y.to_i, 1, 1))
    @context_menu.popup
  end
end
end # module Vimamsa
