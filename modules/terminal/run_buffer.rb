# Run buffers: a shell command run in a terminal (VTE) inside the editor.
# While it runs, the buffer's column shows a RunView (the terminal with a key
# summary above it) over the buffer's text view. When it exits, the buffer
# gets the terminal's text and the run is saved in the run history
# (get_data_path("runs")). doc/terminal_buttons_plan.md, part 1.
#
# Keys: the run buffer is in mode "run" (a minor mode of command). ctrl!
# makes it interactive: every key goes to the program, until ctrl! again.
# ⟦sh!:…⟧ buttons run output-only: no terminal, the output is appended to the
# buffer as it arrives.
require "open3"
require "json"
require "digest"

module Vimamsa
class RunJob
  # buffer id => RunJob
  @jobs = {}
  class << self
    attr_reader :jobs

    def for_buffer(b)
      b && @jobs[b.id]
    end

    # The newest job of a button (or a term.run command), open or not
    def find(key)
      @jobs.values.select { |j| j.key == key }.max_by(&:started)
    end

    def running
      @jobs.values.select(&:running?)
    end
  end

  attr_reader :buf, :command, :cwd, :launched_from, :started, :ended, :exit_code,
              :signal, :output_only, :term, :view, :pid

  def initialize(command, cwd:, launched_from: nil, output_only: false)
    @command = command
    @cwd = cwd
    @launched_from = launched_from
    @output_only = output_only
    @state = :new
    @interactive = false
    @output = +""
  end

  def key
    [@launched_from, @command, @cwd, @output_only]
  end

  def running?
    @state == :running
  end

  def interactive?
    @interactive
  end

  def title
    "$ #{@command}"
  end

  def start
    @started = Time.now
    @buf = create_new_buffer("\n", "run", false)
    @buf.title = title
    @buf.launched_from = @launched_from
    @buf.panel_icon = "▶"
    @buf.close_guard = method(:close_guard)
    RunJob.jobs[@buf.id] = self
    @state = :running
    if @output_only
      start_output_only
    else
      # The text is the terminal's until the command exits
      @buf.read_only = true
      @buf.default_mode = :run
      @buf.mode_stack = [:command, :run]
      start_terminal
    end
    show_buffer
    self
  end

  # In the other column if there are two, else in the current one
  def show_buffer
    g = vma.gui
    if g.two_column
      g.set_active_window(g.active_window[:id] == 1 ? 2 : 1)
    end
    vma.buffers.set_current_buffer(@buf.id)
    # (restoring the buffer's mode stack doesn't set the mode itself)
    vma.kbd.set_mode(:run) if running? && !@output_only && vma.buf.equal?(@buf)
    RunJob.sync_views
    vma.gui.file_panel_refresh
  end

  def start_terminal
    @term = Vte::Terminal.new
    @term.scrollback_lines = cnf.terminal.scrollback!.to_i
    @term.hexpand = true
    @term.vexpand = true
    @term.focusable = true
    @term.signal_connect("child-exited") { |_t, status| finish_wait_status(status) }
    @view = RunView.new(self)
    env = ENV.map { |k, v| "#{k}=#{v}" }
    @pid = @term.spawn(argv: ["/bin/bash", "-c", @command], working_directory: @cwd, envv: env)
    if @pid.nil?
      finish("[could not start: #{@command}]", 127, nil)
    else
      @timer = GLib::Timeout.add(1000) { @view&.update_summary; running? }
    end
  end

  def start_output_only
    @buf.panel_icon = "▶"
    q = Queue.new
    Thread.new do
      begin
        Open3.popen2e("/bin/bash", "-c", @command, chdir: @cwd, pgroup: true) do |stdin, out, wt|
          stdin.close
          @pid = wt.pid
          loop do
            chunk = out.readpartial(65536)
            GLib::Idle.add { append_output(chunk); false }
          end
        rescue EOFError
          st = wt.value
          GLib::Idle.add { finish(nil, st.exitstatus, st.termsig); false }
        end
      rescue SystemCallError => e
        GLib::Idle.add { finish("[could not start: #{e.message}]", 127, nil); false }
      end
    end
  end

  def append_output(chunk)
    return if @buf.nil?
    t = chunk.force_encoding("UTF-8").scrub
    @output << t
    at_end = @buf.pos >= @buf.size - 1
    @buf.insert_txt_at(t, @buf.size - 1)
    @buf.set_pos(@buf.size - 1) if at_end
    @buf.view&.handle_deltas
  end

  # status: the wait status VTE gives (exit code << 8, or the signal)
  def finish_wait_status(status)
    sig = status & 0x7f
    finish(nil, sig == 0 ? (status >> 8) & 0xff : nil, sig == 0 ? nil : sig)
  end

  def finish(error_text, exit_code, signal)
    return unless running?
    @state = :done
    @ended = Time.now
    @exit_code = exit_code
    @signal = signal
    GLib::Source.remove(@timer) if @timer
    @timer = nil
    @kill_timer && GLib::Source.remove(@kill_timer)
    @kill_timer = nil
    leave_interactive if @interactive
    out = @output_only ? @output.to_s : terminal_text
    out = error_text if error_text
    text = out.rstrip
    text = "#{text}\n" unless text.empty?
    text += "#{end_line}\n"
    save_history(out.rstrip)
    @buf.panel_icon = exit_code == 0 ? "✓" : "✗"
    @buf.read_only = false
    @buf.set_content(text)
    @buf.set_pos([text.size - 1, 0].max)
    unless @output_only
      @buf.default_mode = :command
      if vma.buf.equal?(@buf)
        vma.kbd.set_mode_stack([:command])
        vma.kbd.__set_mode(:command)
      else
        @buf.mode_stack = [:command]
      end
    end
    @view&.unparent_from_host
    @view = nil
    @term = nil
    RunJob.sync_views
    vma.gui.file_panel_refresh
    if @force_close
      @buf.close_guard = nil
      vma.buffers.close_buffer(@buf.id)
    elsif !vma.buf.equal?(@buf)
      message("#{@command} finished (#{exit_desc})")
    end
  end

  def exit_desc
    @signal ? "killed" : "exit #{@exit_code}"
  end

  def end_line
    "[#{exit_desc} · #{format("%.1f", @ended - @started)} s · #{@started.strftime("%Y-%m-%d %H:%M")}]"
  end

  # Scrollback and screen, trailing blanks off each line and at the end
  def terminal_text
    return "" if @term.nil?
    adj = @term.vadjustment
    first = adj ? adj.lower.to_i : 0
    last = adj ? adj.upper.to_i : @term.row_count
    txt = @term.get_text_range_format(:text, first, 0, last, @term.column_count - 1)&.first.to_s
    txt.lines.map(&:rstrip).join("\n").rstrip
  end

  def elapsed
    ((@ended || Time.now) - @started).round
  end

  def save_history(out)
    dir = get_data_path("runs/#{@started.strftime("%Y-%m")}")
    FileUtils.mkdir_p(dir)
    slug = @command.gsub(/[^A-Za-z0-9._-]+/, "_")[0, 40].sub(/\A_+/, "").sub(/_+\z/, "")
    fn = File.join(dir, "#{@started.strftime("%Y%m%d-%H%M%S")}-#{slug.empty? ? "run" : slug}.txt")
    fn = fn.sub(/\.txt\z/, "-#{@buf.id}.txt") if File.exist?(fn)
    head = ["# command: #{@command}", "# cwd: #{@cwd}"]
    head << "# launched from: #{@launched_from}" if @launched_from
    head += ["# started: #{@started.strftime("%Y-%m-%d %H:%M:%S")}",
             "# duration: #{format("%.1f", @ended - @started)} s",
             "# exit: #{@signal ? "killed (signal #{@signal})" : @exit_code}"]
    head = head.join("\n") + "\n\n"
    out = RunJob.history_tail(out, cnf.terminal.run_history_max_bytes!.to_i, head.bytesize + 1)
    File.write(fn, head + out + "\n")
    @history_file = fn
  rescue SystemCallError => e
    message("Run history not saved: #{e.message}")
  end
  attr_reader :history_file

  # out, or when it doesn't fit in limit bytes (less the reserved ones, the
  # file's header) its last whole lines after a note of what was cut.
  # limit <= 0: no limit.
  def self.history_tail(out, limit, reserved = 0)
    return out if limit <= 0
    max = limit - reserved
    return out if out.bytesize <= max
    note = "[... %d bytes cut: run history files keep at most cnf.terminal.run_history_max_bytes ...]\n"
    keep = [max - (note % out.bytesize).bytesize - 1, 0].max
    tail = out.byteslice(out.bytesize - keep, keep).scrub("")
    tail = tail.sub(/\A[^\n]*\n/, "") if tail.size < out.size # start at a whole line
    (note % (out.bytesize - tail.bytesize)) + tail
  end

  # SIGTERM to the command's process group, SIGKILL 2 s later
  def kill
    return unless running? && @pid
    signal_group("TERM")
    @kill_timer = GLib::Timeout.add(2000) { signal_group("KILL") if running?; @kill_timer = nil; false }
  end

  def signal_group(sig)
    Process.kill(sig, -@pid)
  rescue Errno::ESRCH, Errno::EPERM
    begin
      Process.kill(sig, @pid)
    rescue Errno::ESRCH, Errno::EPERM
    end
  end

  # Closing a running buffer asks first; yes kills the command and closes
  # the buffer once it has exited
  def close_guard
    return true unless running?
    Gui.confirm("#{title} is still running. Kill it and close the buffer?",
                proc { @force_close = true; kill })
    false
  end

  # Text so far, in a new plain buffer
  def snapshot
    return message("Nothing to copy") unless running?
    txt = @output_only ? @output.to_s : terminal_text
    b = create_new_buffer(txt + "\n", "snapshot")
    b.title = "#{title} (snapshot #{Time.now.strftime("%H:%M:%S")})"
    vma.buf.refresh_title
  end

  def scroll(lines)
    adj = @term&.vadjustment
    return unless adj
    adj.value = (adj.value + lines).clamp(adj.lower, [adj.upper - adj.page_size, adj.lower].max)
  end

  def page(fraction)
    adj = @term&.vadjustment
    scroll((adj.page_size * fraction).round) if adj
  end

  def scroll_to(where)
    adj = @term&.vadjustment
    return unless adj
    adj.value = where == :top ? adj.lower : [adj.upper - adj.page_size, adj.lower].max
  end

  # ctrl!: keys go to the program, until ctrl! again
  def enter_interactive
    return if @output_only || !running? || @term.nil?
    @interactive = true
    vma.gui.kbd_passthrough = true
    last = nil
    vma.gui.passthrough_watch = proc do |keyval, ev, state = nil|
      ctrl = [Gdk::Keyval::KEY_Control_L, Gdk::Keyval::KEY_Control_R].include?(keyval) ||
             # Caps Lock remapped to Control (e.g. in GNOME Tweaks) still sends
             # Caps_Lock, with Control in the state on release (key_names.rb)
             (keyval == Gdk::Keyval::KEY_Caps_Lock && state&.control_mask?)
      if ev == :key_press
        last = keyval
        interactive_key(keyval)
      elsif ctrl && last == keyval
        GLib::Idle.add { leave_interactive; false }
        nil
      end
    end
    # (VSourceView#draw_cursor, after this key's action, leaves the focus
    # alone while keys pass through)
    @term.grab_focus
    @view&.update_summary
  end

  # ctrl-shift-c / ctrl-shift-v in interactive mode: copy / paste, as in
  # terminal programs. true: the key doesn't go to the program.
  def interactive_key(keyval)
    m = vma.kbd.modifiers
    return nil unless m[:ctrl] && m[:shift]
    case keyval
    when Gdk::Keyval::KEY_C, Gdk::Keyval::KEY_c then copy_selection
    when Gdk::Keyval::KEY_V, Gdk::Keyval::KEY_v then paste
    else return nil
    end
    true
  end

  def selected_text
    @term&.get_text_selected(Vte::Format::TEXT).to_s
  rescue StandardError
    ""
  end

  # The terminal's selection to the clipboard and the registers (so p in a
  # buffer puts it too)
  def copy_selection
    t = selected_text
    return message("Nothing selected (select with the mouse)") if t.empty?
    vma.clipboard.set(t)
    message("Copied #{t.lines.size > 1 ? "#{t.lines.size} lines" : "\"#{t[0, 40]}\""}")
  end

  # The system clipboard to the program, as typed (bracketed paste if it asks)
  def paste
    return unless running? && @term
    @term.paste_clipboard
  end

  def leave_interactive
    return unless @interactive
    @interactive = false
    vma.gui.passthrough_watch = nil
    vma.gui.kbd_passthrough = false
    @view&.update_summary
    vma.buf&.view&.grab_focus
  end

  # Each column that shows a running run buffer has its RunView over the
  # text view; others have none. Called after buffer switches and when a run
  # starts or ends.
  def self.sync_views
    g = vma.gui
    return unless g&.windows
    wanted = {}.compare_by_identity # view => the overlay of its column
    g.windows.each do |_id, w|
      b = (w[:sw]&.child&.bufo rescue nil)
      job = for_buffer(b)
      wanted[job.view] = w[:overlay] if job&.view
    end
    @jobs.each_value do |j|
      v = j.view
      next if v.nil?
      target = wanted[v]
      if target.nil?
        v.unparent_from_host
      elsif !v.host.equal?(target)
        v.show_in(target)
      end
    end
    # A terminal left interactive by a buffer switch goes back to run mode
    @jobs.each_value { |j| j.leave_interactive if j.interactive? && !vma.buf.equal?(j.buf) }
  end
end

# The terminal of a running command, with a two-row key summary above it
class RunView < Gtk::Box
  attr_reader :host

  def initialize(job)
    super(:vertical, 0)
    @job = job
    add_css_class("run-view")
    @summary = Gtk::Label.new
    @summary.xalign = 0
    @summary.margin_start = 6
    @summary.margin_top = 3
    @summary.margin_bottom = 3
    append(@summary)
    append(job.term)
    self.hexpand = true
    self.vexpand = true
    self.halign = :fill
    self.valign = :fill
    apply_theme
    update_summary
  end

  def apply_theme
    # The terminal's colors: cnf.terminal.foreground / background / palette
    fg = cnf.terminal.foreground!.to_s
    bg = cnf.terminal.background!.to_s
    palette = Array(cnf.terminal.palette!).map(&:to_s)
    css = Gtk::CssProvider.new
    css.load(data: ".run-view { background-color: #{bg}; color: #{fg}; }")
    style_context.add_provider(css, Gtk::StyleProvider::PRIORITY_APPLICATION)
    @summary.style_context.add_provider(css, Gtk::StyleProvider::PRIORITY_APPLICATION)
    begin
      pal = palette.size == 16 ? palette.map { |c| Gdk::RGBA.parse(c) } : nil
      @job.term.set_colors(Gdk::RGBA.parse(fg), Gdk::RGBA.parse(bg), pal)
    rescue StandardError => e
      debug "run view colors: #{e.message}"
    end
    add_context_menu
  end

  # Right-click in the terminal: Copy (with a selection) / Paste
  def add_context_menu
    click = Gtk::GestureClick.new
    click.button = 3
    click.signal_connect("pressed") { |_g, _n, x, y| show_context_menu(x, y) }
    @job.term.add_controller(click)
  end

  def show_context_menu(x, y)
    items = []
    items << ["Copy", -> { @job.copy_selection }] unless @job.selected_text.empty?
    items << ["Paste", -> { @job.paste }]
    box = Gtk::Box.new(:vertical, 0)
    pop = Gtk::Popover.new
    pop.set_parent(@job.term)
    pop.set_pointing_to(Gdk::Rectangle.new(x.to_i, y.to_i, 1, 1))
    chosen = nil
    items.each do |label, act|
      btn = Gtk::Button.new(label: label)
      btn.set_has_frame(false)
      btn.signal_connect("clicked") { chosen = act; pop.popdown }
      box.append(btn)
    end
    pop.child = box
    # The action runs once the popover has closed (its grab is gone)
    pop.signal_connect("closed") do
      pop.unparent
      act = chosen
      GLib::Idle.add { act&.call; false } if act
    end
    pop.popup
  end

  def update_summary
    j = @job
    first = if j.interactive?
              "<b>INTERACTIVE</b>   <b>ctrl!</b> back to run mode   <b>ctrl-shift-c</b> copy   <b>ctrl-shift-v</b> paste"
            else
              "<b>RUN</b>   <b>ctrl!</b> interactive   <b>j/k</b> scroll   <b>y</b> copy   <b>p</b> paste   " \
              "<b>b</b> back   <b>K</b> kill   <b>Y</b> snapshot   <b>?</b> help"
            end
    cwd = j.cwd.to_s.sub(/\A#{Regexp.escape(Dir.home)}/, "~")
    second = "#{CGI.escapeHTML(j.title)}   running #{j.elapsed} s   cwd #{CGI.escapeHTML(cwd)}"
    @summary.markup = "#{first}\n<span alpha='70%'>#{second}</span>"
  end

  # The summary's text (tests)
  def summary_text
    @summary.text
  end

  def show_in(overlay)
    unparent_from_host
    overlay.add_overlay(self)
    @host = overlay
  end

  def unparent_from_host
    return unless @host
    @host.remove_overlay(self)
    @host = nil
  end
end
end # module Vimamsa

# Run command in a run buffer. cwd: the launching file's directory by default.
# A finished run of the same command from the same file is closed (its text
# is in the run history); a running one is shown instead of starting another.
def term_run(command, cwd: nil, launched_from: nil, output_only: false)
  command = command.to_s.strip
  return message("No command") if command.empty?
  launched_from = File.expand_path(launched_from) if launched_from
  cwd ||= launched_from ? File.dirname(launched_from) : Dir.pwd
  cwd = File.expand_path(cwd)
  return message("No such directory: #{cwd}") unless File.directory?(cwd)
  job = Vimamsa::RunJob.new(command, cwd: cwd, launched_from: launched_from, output_only: output_only)
  old = Vimamsa::RunJob.find(job.key)
  if old && vma.buffers.list.any? { |b| b.equal?(old.buf) }
    if old.running?
      old.show_buffer
      return old
    end
    old.buf.close_guard = nil
    vma.buffers.close_buffer(old.buf.id, auto_open: false)
  end
  job.start
end

def term_run_job
  Vimamsa::RunJob.for_buffer(vma.buf)
end

def term_run_prompt
  from = vma.buf&.fname
  gui_one_input_action("Run command", "Command:", "Run",
                       proc { |cmd| term_run(cmd, launched_from: from) })
end

# The current line, or the visual selection
def term_run_line
  b = vma.buf
  cmd = b.visual_mode? ? b.get_current_selection.to_s : b.get_current_line.to_s
  b.end_visual_mode if b.visual_mode?
  term_run(cmd.strip, launched_from: b.fname)
end

def term_show_run_history
  dir = get_data_path("runs")
  FileUtils.mkdir_p(dir)
  fm = Vimamsa::FileManager.new
  fm.run
  fm.dir_to_buf(dir)
  vma.kbd.set_mode(:file_exp)
end

# ── ⟦sh:LABEL|COMMAND|CWD⟧ buttons (hpt_markup.rb draws them) ──────────────
# A button runs without asking only when its command is trusted: the first
# time, a dialog shows the command (Run once / Always for this command /
# Cancel). "Always" stores, under the file's real path, a SHA-256 of that one
# command (kind, command and cwd), so the file's other commands, and a changed
# one, still ask. Files under cnf.hpt.trusted_dirs never ask.

def term_trust_file_path
  get_data_path("trusted_commands.json")
end

def term_trust_store
  h = JSON.parse(File.read(term_trust_file_path))
  h.is_a?(Hash) ? h : {}
rescue StandardError
  {}
end

# SHA-256 of one button's command (hpt_parse_sh's info, kind sh / sh!)
def term_command_hash(kind, info)
  Digest::SHA256.hexdigest([kind, info[:command], info[:cwd].to_s].join("\0"))
end

def term_file_key(b)
  return nil if b.fname.nil?
  File.realpath(b.fname) rescue File.expand_path(b.fname)
end

def term_trusted?(b, kind, info)
  real = term_file_key(b)
  return false if real.nil?
  dirs = Array(cnf.hpt.trusted_dirs!).map { |d| (File.realpath(File.expand_path(d)) rescue File.expand_path(d)) }
  return true if dirs.any? { |d| real == d || real.start_with?(d.chomp("/") + "/") }
  # (an entry from before 0.1.30 is a hash of all the file's commands: a String, so it asks again)
  Array(term_trust_store[real]).include?(term_command_hash(kind, info))
end

def term_trust(b, kind, info)
  real = term_file_key(b)
  return if real.nil?
  store = term_trust_store
  list = store[real].is_a?(Array) ? store[real] : []
  h = term_command_hash(kind, info)
  store[real] = list | [h]
  File.write(term_trust_file_path, JSON.pretty_generate(store))
end

# The handler for sh / sh! buttons. info: hpt_parse_sh's { label:, command:, cwd: }
def term_button_run(kind, info, b)
  dir = b.fname ? File.dirname(b.fname) : Dir.pwd
  cwd = info[:cwd] ? File.expand_path(info[:cwd], dir) : dir
  run = proc { term_run(info[:command], cwd: cwd, launched_from: b.fname, output_only: kind == "sh!") }
  return run.call if term_trusted?(b, kind, info)
  shown = cwd.sub(/\A#{Regexp.escape(Dir.home)}/, "~")
  params = { "title" => "Run this command?\n\n<tt>$ #{CGI.escapeHTML(info[:command])}</tt>\nin #{CGI.escapeHTML(shown)}",
             "inputs" => { "once" => { label: "Run once", type: :button, default_focus: true } } }
  params["inputs"]["always"] = { label: "Always for this command", type: :button } if b.fname
  params[:callback] = proc do |ret|
    term_trust(b, kind, info) if ret["always"] == "submit"
    run.call
  end
  $term_trust_last_params = params # tests
  PopupFormGenerator.new(params).run
  nil
end

# Buttons drawn before the module was turned on (or off) get the right look
def term_redraw_buttons
  vma.buffers.list.each { |x| x.hpt_retag(0, x.size) if x.hpt_hidden }
end

# [id, keys in mode run, proc, description]
def run_key_actions = [
  ["term.run.interactive", ["ctrl!"], proc { term_run_job&.enter_interactive }, "Run buffer: keys to the program (ctrl! again: back)"],
  ["term.run.scroll_down", ["j", "down"], proc { term_run_job&.scroll(1) }, "Run buffer: scroll down"],
  ["term.run.scroll_up", ["k", "up"], proc { term_run_job&.scroll(-1) }, "Run buffer: scroll up"],
  ["term.run.page_down", ["ctrl-d", "pagedown"], proc { term_run_job&.page(0.5) }, "Run buffer: half a page down"],
  ["term.run.page_up", ["ctrl-u", "pageup"], proc { term_run_job&.page(-0.5) }, "Run buffer: half a page up"],
  ["term.run.top", ["g g"], proc { term_run_job&.scroll_to(:top) }, "Run buffer: scroll to the top"],
  ["term.run.bottom", ["G"], proc { term_run_job&.scroll_to(:bottom) }, "Run buffer: scroll to the bottom"],
  ["term.run.back", ["b", "tab"], proc { call_action("buf.switch.last") }, "Run buffer: back to the previous buffer (the command keeps running)"],
  ["term.run.kill", ["K"], proc { term_run_job&.kill }, "Run buffer: kill the command"],
  ["term.run.copy", ["y"], proc { term_run_job&.copy_selection }, "Run buffer: copy the terminal's selection"],
  ["term.run.paste", ["p"], proc { term_run_job&.paste }, "Run buffer: paste the clipboard into the program"],
  ["term.run.snapshot", ["Y"], proc { term_run_job&.snapshot }, "Run buffer: copy the text so far into a new buffer"],
  ["term.run.help", ["?"], proc {
    message("Run buffer: ctrl! interactive (ctrl! again: back) · j/k scroll · ctrl-d/u half page · " \
            "gg/G top/bottom · y copy selection · p paste · b back · K kill · Y snapshot · " \
            "interactive: ctrl-shift-c / ctrl-shift-v copy / paste")
  }, "Run buffer: key help"],
]

def run_buffer_init
  vma.kbd.add_minor_mode("run", :run, :command)
  reg_act("term.run", proc { term_run_prompt }, "Run a command in a terminal buffer")
  reg_act("term.run.line", proc { term_run_line }, "Run the current line (or the selection) in a terminal buffer")
  reg_act("term.runs", proc { term_show_run_history }, "Show the run history (outputs of finished commands)")
  run_key_actions.each do |id, keys, pr, desc|
    reg_act(id, pr, desc)
    bindkey keys.map { |k| "run #{k}" }.join(" || "), id, keywords: "terminal"
  end
  hpt_register_link_handler("sh", proc { |kind, info, b| term_button_run(kind, info, b) })
  term_redraw_buttons
  unless $run_buffer_hooks
    $run_buffer_hooks = true
    vma.hook.register(:change_buffer, proc { |_b| GLib::Idle.add { Vimamsa::RunJob.sync_views; false } })
    vma.hook.register(:buffer_closed, proc { |b| Vimamsa::RunJob.jobs.delete(b.id) })
    vma.hook.register(:shutdown, proc { Vimamsa::RunJob.running.each { |j| j.signal_group("KILL") } })
  end
end

def run_buffer_disable
  Vimamsa::RunJob.running.each(&:kill)
  hpt_unregister_link_handler("sh")
  term_redraw_buttons
  unbindkey "run", include_child_nodes: true
  (run_key_actions.map(&:first) + %w[term.run term.run.line term.runs]).each { |id| unreg_act(id) }
end
