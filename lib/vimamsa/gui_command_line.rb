
module Vimamsa
# Interactive command line at the bottom of the window, like vim's ":".
# Lives in the minibuffer area (shares the Gtk::Stack with the message label).
#
# Input is Ruby code by default, evaluated at top level, so the whole editor
# API is available: buf, vma, cnf, bufs, registered helper methods, etc.
# Config changes are plain Ruby assignments:
#   :cnf.font.size = 14
# Local variables persist between invocations (TOPLEVEL_BINDING).
#
# Convenience forms checked before Ruby eval:
#   :!cmd       run cmd in a shell, output to a new buffer
#   :42         jump to line 42
#   :e PATH     open file
#   :w  :q  :wq save / quit / save-and-quit
#   :reg        show the registers (also :registers, :di, :display)
#
# Actions run with a.<id>!, e.g. :a.buf.save! — tab completes the id after
# "a." one level at a time (namespaces, then the segments below them).
#
# Elsewhere tab completes the word before the cursor as a file path
# (:e ~/Doc<tab>, :!cat /proc/cpu<tab>). Relative paths, here and in :e and
# :!, are relative to the current file's directory (the working directory
# for an unsaved buffer).
class CommandLine
  attr_reader :history, :entry

  HISTORY_FILE = "cmd_history.txt" # in the data dir
  HISTORY_MAX = 100

  def initialize(css_provider)
    @active = false
    @history = load_history
    @hist_idx = nil

    prompt = Gtk::Label.new(":")
    prompt.add_css_class("minibuf")
    prompt.style_context.add_provider(css_provider)

    @entry = Gtk::Entry.new
    @entry.hexpand = true
    @entry.has_frame = false
    @entry.add_css_class("minibuf")
    @entry.style_context.add_provider(css_provider)

    @box = Gtk::Box.new(:horizontal, 0)
    @box.append(prompt)
    @box.append(@entry)

    @entry.signal_connect("activate") do
      line = @entry.text
      close
      execute(line)
    end

    keyctr = Gtk::EventControllerKey.new
    keyctr.signal_connect "key-pressed" do |_ctr, keyval, _keycode, _state|
      case Gdk::Keyval.to_name(keyval)
      when "Escape"
        close
        true
      when "Up"
        history_move(1)
        true
      when "Down"
        history_move(-1)
        true
      when "Tab", "ISO_Left_Tab"
        complete
        true # keep focus in the entry
      else
        false
      end
    end
    @entry.add_controller(keyctr)

    # Clicking elsewhere abandons the command line (like vim losing ":" focus)
    focusctr = Gtk::EventControllerFocus.new
    focusctr.signal_connect("leave") { close }
    @entry.add_controller(focusctr)
  end

  # The outermost widget, added to the minibuffer stack as "cmdline".
  def widget
    @box
  end

  def active?
    @active
  end

  def start
    return if @active
    @active = true
    @hist_idx = nil
    @entry.text = ""
    vma.gui.cmd_line_show
    @entry.grab_focus
  end

  def close
    return if !@active
    @active = false
    vma.gui.cmd_line_hide
  end

  # Parse and run one command line. Public so tests and other code can drive
  # the command line without the GUI entry.
  def execute(line)
    line = line.strip
    return if line.empty?
    add_to_history(line)

    case line
    when /\A!(.+)\z/m
      shell_to_buffer(Regexp.last_match(1).strip)
    when /\A\d+\z/
      buf.jump_to_line(line.to_i)
    when "w"
      buf.save
    when "q"
      exec_action("app.quit")
    when "wq"
      # Quit only once the file is written: not when saving failed, and not
      # while Save As or the file format question is still open
      exec_action("app.quit") if buf.save == true
    when "reg", "registers", "di", "display"
      exec_action("edit.register.list")
    when "intro"
      exec_action("help.intro")
    when /\Ae\s+(\S.*)\z/
      open_new_file(File.expand_path(unescape_path(Regexp.last_match(1).strip), base_dir))
    else
      eval_ruby(line)
    end
  end

  # Complete the action id after "a." before the cursor: the only candidate,
  # or the candidates' common prefix, with the candidates shown as a message.
  # Returns the candidates.
  def complete_action_id
    pos = @entry.position
    text = @entry.text
    before = text[0, pos]
    m = before.match(/(?<![\w.])a\.([a-z0-9_.]*)\z/)
    return [] if m.nil?
    prefix = m[1]
    cands = vma.actions.complete(prefix[0, (prefix.rindex(".") || -1) + 1])
    cands = cands.select { |c| c.start_with?(prefix) }
    return cands if cands.empty?
    common = cands.reduce { |x, y|
      i = 0
      i += 1 while i < x.size && i < y.size && x[i] == y[i]
      x[0, i]
    }
    # one action that is also a parent ("buf.save", "buf.save."): stop at it
    common = cands[0] if cands.size == 2 && cands[1] == cands[0] + "."
    if common.size > prefix.size
      @entry.text = before[0, before.size - prefix.size] + common + text[pos..]
      @entry.set_position(pos + common.size - prefix.size)
    end
    message(cands.join("  ")) if cands.size > 1
    cands
  end

  # Tab: an action id after "a.", else a file path. Returns the candidates.
  def complete
    r = complete_action_id
    r.empty? ? complete_path : r
  end

  # Directory that relative paths are relative to: the current file's, or
  # the working directory for an unsaved buffer.
  def base_dir
    fn = vma.buf&.fname
    fn ? File.dirname(fn) : Dir.pwd
  end

  COMPLETE_LIST_MAX = 40 # candidates shown in the message

  # Complete the word before the cursor as a file path: the only match in
  # place (with "/" for a directory), or the matches' common prefix, with the
  # matches shown as a message. Spaces and shell characters in the completed
  # name are backslash-escaped. Returns the matches.
  def complete_path
    pos = @entry.position
    text = @entry.text
    before = text[0, pos]
    word = before[/(?:\\.|[^\s\\])*\z/]
    # An empty word only after ":e " or a shell command
    return [] if word.empty? && before !~ /\A(e|!.*)\s\z/
    path = unescape_path(word)
    dpart = path[/\A.*\//] || ""
    base = path[dpart.size..]
    dir = dpart.empty? ? base_dir : File.expand_path(dpart, base_dir)
    names = Dir.children(dir).select { |n| n.start_with?(base) } rescue []
    names = names.reject { |n| n.start_with?(".") } unless base.start_with?(".")
    names = names.sort.map { |n| File.directory?(File.join(dir, n)) ? n + "/" : n }
    return names if names.empty?
    common = names.reduce { |x, y|
      i = 0
      i += 1 while i < x.size && i < y.size && x[i] == y[i]
      x[0, i]
    }
    if common.size > base.size
      repl = escape_path(dpart + common)
      @entry.text = before[0, before.size - word.size] + repl + text[pos..]
      @entry.set_position(pos - word.size + repl.size)
    end
    if names.size > 1
      shown = names.first(COMPLETE_LIST_MAX).join("  ")
      shown += "  … (#{names.size})" if names.size > COMPLETE_LIST_MAX
      message(shown)
    end
    names
  end

  # Backslash-escape what a shell would split or expand; ~ at the start stays.
  def escape_path(p)
    p.gsub(/[^\w\/.~+,:@%=-]/) { |c| "\\" + c }
  end

  def unescape_path(p)
    p.gsub(/\\(.)/, '\1')
  end

  private

  # Run Ruby at top level; locals persist across invocations because
  # TOPLEVEL_BINDING is reused. Result (or error) is echoed to the minibuffer.
  def eval_ruby(code)
    result = eval(code, TOPLEVEL_BINDING)
    s = (result.inspect rescue result.class.to_s)
    s = s[0, 200] + "…" if s.size > 200
    message("=> #{s}")
  rescue SystemExit, SignalException
    raise
  rescue Exception => e
    message("ERROR: #{e.class}: #{e.message}")
  end

  # Run a shell command in a background thread; open stdout (+stderr) in a
  # new buffer. GTK work is marshalled back onto the main loop.
  def shell_to_buffer(cmd)
    return if cmd.empty?
    dir = base_dir
    dir = Dir.pwd unless File.directory?(dir)
    Thread.new do
      begin
        require "open3"
        stdout, stderr, status = Open3.capture3(cmd, chdir: dir)
        GLib::Idle.add do
          out = stdout
          out += "\n[stderr]\n#{stderr}" if !stderr.empty?
          out = "(no output)\n" if out.empty?
          create_new_buffer(out, "shellcmd")
          message("!#{cmd}: exit status #{status.exitstatus}") if !status.success?
          false
        end
      rescue Exception => e
        GLib::Idle.add do
          message("ERROR: !#{cmd}: #{e.message}")
          false
        end
      end
    end
  end

  # ── History ────────────────────────────────────────────────────────────────

  # dir: 1 = older, -1 = newer. Leaving the newest entry restores the text
  # that was being typed before browsing started.
  def history_move(dir)
    return if @history.empty?
    if @hist_idx.nil?
      return if dir < 0
      @pending_text = @entry.text
      @hist_idx = 0
    else
      @hist_idx += dir
    end
    if @hist_idx < 0
      @hist_idx = nil
      @entry.text = @pending_text.to_s
    else
      @hist_idx = @history.size - 1 if @hist_idx >= @history.size
      @entry.text = @history[@history.size - 1 - @hist_idx]
    end
    @entry.set_position(-1)
  end

  def add_to_history(line)
    @history.delete(line)
    @history << line
    @history = @history.last(HISTORY_MAX)
    save_history
  end

  def load_history
    f = get_data_path(HISTORY_FILE)
    return [] if !File.exist?(f)
    File.readlines(f, chomp: true).reject(&:empty?).last(HISTORY_MAX)
  rescue StandardError
    []
  end

  def save_history
    return if ARGV.include?("--test") # don't pollute history from test runs
    f = get_data_path(HISTORY_FILE)
    return if !Dir.exist?(File.dirname(f))
    File.write(f, @history.join("\n") + "\n")
  rescue StandardError
  end
end
end # module Vimamsa
