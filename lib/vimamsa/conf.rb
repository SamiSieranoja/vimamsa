
# Set conf value by:
#   cnf.foo.bar.baz = 3

# Get conf value by:
# cnf.foo.bar.baz?
# cnf.foo.bar.baz!
# get(cnf.foo.bar.baz)
# (All ways get the same result)

$confh = Hash.new { |h, k| h[k] = Hash.new(&h.default_proc) }
# set cnf.foo.bar.baz, 3
# => $confh = {:foo=>{:bar=>{:baz=>3}}}
def set(_id, val)
  a = $confh
  id = _id.to_a.dup
  last = id.pop
  for x in id
    a = a[x]
  end
  a[last] = val
end

def get(id)
  id = id.to_a
  a = $confh
  for x in id
    return nil if a[x].nil?
    return nil if a.empty?
    a = a[x]
  end
  return a
end

class ConfId
  def initialize(first)
    @id = [first]
  end

  def method_missing(method_name, *args)
    # pp "asize:#{args.size}"
    if m = method_name.match(/(.*)=$/)
      @id << m[1].to_sym
      # pp [@id, args[0]]
      set(self, args[0])
      return args[0]
    elsif m = method_name.match(/(.*)[\!\?]$/)
      @id << m[1].to_sym
      r = get(self)

      if r.class == Hash and r.empty?
        # The accessed key was not defined
        return nil
      else
        return r
      end
    else
      @id << method_name
    end

    return self
  end

  def to_s
    @id.join(".")
  end

  def to_a
    return @id
  end
end

class Conf
  attr_reader :confh

  def initialize()
    @id = []
    @confh = Hash.new { |h, k| h[k] = Hash.new(&h.default_proc) }
  end

  def method_missing(method_name, *args)
    c = ConfId.new(method_name)

    #TODO: improve
    if m = method_name.match(/(.*)[\!\?]$/)
      c = ConfId.new(m[1])
      return get(c)
    end

    if m = method_name.match(/(.*)=$/)
      c = ConfId.new(m[1])
      set(c, args[0])
      return args[0]
    end

    return c
  end
end

$vimamsa_conf = Conf.new

def cnf()
  return $vimamsa_conf
end

# Read a config value by key path array.
# Uses the cnf accessor chain so key types match cnf.xxx! reads.
# Example:
#   cnf_get([:tab, :width])   # => 2
#   cnf_get([:style_scheme])  # => "molokai_edit"
def cnf_get(key)
  obj = cnf
  key[0..-2].each { |k| obj = obj.public_send(k) }
  obj.public_send(:"#{key.last}!")
end

# Write a config value by key path array.
# Uses the cnf accessor chain so the value is readable via cnf.xxx!
# Example:
#   cnf_set([:tab, :width], 4)
#   cnf_set([:style_scheme], "soviet_cockpit")
def cnf_set(key, val)
  obj = cnf
  key[0..-2].each { |k| obj = obj.public_send(k) }
  obj.public_send(:"#{key.last}=", val)
end

cnf.indent_based_on_last_line = true
cnf.extensions_to_open = [".txt", ".h", ".c", ".cpp", ".hpp", ".rb", ".inc", ".php", ".sh", ".m", ".gd", ".js", ".py"]
cnf.default_search_extensions = ["txt", "rb"]

cnf.log.verbose = 1
cnf.lsp.enabled = false
cnf.fexp.experimental = false
cnf.experimental = false

cnf.autocomplete.enabled = false      # opt-in: enable in custom.rb
cnf.autocomplete.auto_trigger = true  # popup while typing (false: manual key only)
cnf.autocomplete.min_chars = 2        # min typed word chars before auto popup
cnf.autocomplete.max_items = 50       # candidates kept in the list
cnf.autocomplete.visible_items = 10   # popup height in rows, rest scrolls
cnf.autocomplete.lsp.enabled = true   # effective only if cnf.lsp.enabled
cnf.autocomplete.lsp.debounce = 0.15  # seconds to wait before asking the server

cnf.kbd.show_prev_action = true

cnf.keybindings.scheme = "vimlike"  # "vimlike" | "notepad" (applied on restart)

cnf.tab.width = 4
# Saving a file whose encoding / line endings are not UTF-8 + \n:
# "ask" (once per file), "keep" (original format) or "convert" (UTF-8 + \n)
cnf.file_format.on_save = "ask"
cnf.tab.to_spaces_default = false
cnf.tab.to_spaces_languages = ["c", "java", "ruby", "hyperplaintext", "php", "python"]
cnf.tab.to_spaces_not_languages = ["makefile"]
cnf.workspace_folders = []

cnf.match.highlight.color = "#10bd8e"

cnf.flash.enabled = true    # briefly flash the range yanked/deleted (y ', d ', d w, ...)
cnf.flash.duration = 0.15   # seconds the flash stays visible

cnf.easy_jump.glow = false  # glow around easy jump labels (slower without a GPU)
cnf.key_hint.y_offset = 4  # px between the cursor's row and the key hint below it (above it if no room)

cnf.help.button_style = "solid"  # buttons on help pages: flat / link / pill / solid / key (intro_page.rb)
cnf.intro.show_on_startup = true  # the introduction page (Help ▸ Introduction) at the next start; set false once shown
cnf.fold.start_closed = true  # collapse {{{ ... }}} marker folds when a file is loaded

cnf.modules.color_highlight.enabled = true   # paint #rrggbb hex codes with their color

cnf.terminal.scrollback = 10000  # lines a run buffer's terminal keeps (terminal module)
# Largest run history file (get_data_path("runs")); longer output keeps its end. 0: no limit
cnf.terminal.run_history_max_bytes = 1_000_000
# The run buffers' terminal colors: foreground, background, the 16 ANSI colors
cnf.terminal.foreground = "#deddda"
cnf.terminal.background = "#000000"
cnf.terminal.palette = %w[#073542 #dc352f #b3faa7 #b58c00 #2686d2 #d3367e #2aa19c #eee9d5
                          #002b36 #cb4e16 #586e75 #657a83 #839396 #6c6fc4 #93a1a0 #fdf7e3]
cnf.hpt.hide_markup = false  # hide hyperplaintext marks (⦁ ╱ ❙ ◼ ⟦⟧) in new .txt buffers (C , / toggles)
cnf.hpt.trusted_dirs = []  # ⟦sh:…⟧ buttons in files under these directories run without asking
# shift! in Insert mode: a picker for these (a "|" in a snippet is where the cursor goes)
cnf.hpt.insert_chars = ["⟦", "⟧", "⦁", "╱", "❙", "◼", "⟦sh:|⟧"]

cnf.lsp.enabled = false

cnf.font.size = 11
cnf.font.family = "Monospace"

cnf.startup_file=false

cnf.macro.animation_delay = 0.02

cnf.undo.group_threshold = 1.8 # seconds of inactivity before starting a new undo group
# true: an Insert-mode session (i ... esc) is one undo step, as in vim, also
# when you pause while typing. false: a pause of group_threshold seconds
# starts a new undo step, so a long session can be undone in parts.
cnf.undo.insert_one_step = false

# Edit history (buffer_history.rb, history_log.rb): every change is logged to a
# history file, so unsaved changes survive a crash
cnf.history.enabled = true
cnf.history.location = "beside"  # "beside": <folder>/.vimamsa/<name>.hist; "data_dir": the data dir
cnf.history.max_kb = 100         # per file; the oldest undo steps go first; 0 or nil: no limit

cnf.paste.cursor_at_start = false

# Drag selected text with the mouse to move it. Pressing inside the selection
# then starts a move instead of a new selection.
cnf.mouse.drag_selection = true

# Start with the window size and columns/panels the editor had when it was
# last closed (saved per screen resolution, see VMAgui#save_window_layout).
cnf.restore_layout = true

cnf.auto_chmod_exec = true

# Auto-format commands. %{file} is replaced with the (escaped) temp file path.
# mode :stdout  — command writes formatted output to stdout
# mode :inplace — command modifies %{file} in place
# Override or extend in custom.rb, e.g.:
#   cnf.auto_format.formatters!["ruby"] = { cmd: "rubocop -a --no-color 2>/dev/null %{file}", mode: :inplace, ignore_exit_code: true, ext: ".rb" }
cnf.auto_format.formatters = {
  "c"          => { cmd: "clang-format -style='{BasedOnStyle: LLVM, ColumnLimit: 100, SortIncludes: false}' %{file}", mode: :stdout },
  "chdr"       => { cmd: "clang-format -style='{BasedOnStyle: LLVM, ColumnLimit: 100, SortIncludes: false}' %{file}", mode: :stdout },
  "cpp"        => { cmd: "clang-format -style='{BasedOnStyle: LLVM, ColumnLimit: 100, SortIncludes: false}' %{file}", mode: :stdout },
  "cpphdr"     => { cmd: "clang-format -style='{BasedOnStyle: LLVM, ColumnLimit: 100, SortIncludes: false}' %{file}", mode: :stdout },
  "Javascript" => { cmd: "clang-format %{file}",                                                                       mode: :stdout },
  "ruby"       => { cmd: "rufo %{file}",  mode: :inplace, ext: ".rb", ignore_exit_code: true },
}

# Comment character rules: checked in order, first match wins.
# Each entry is { pattern: /regexp/, char: "string" } matched against the filename.
# Add entries in custom.rb, e.g.:
#   cnf.comment_chars! << { pattern: /\.py$/, char: "#" }
cnf.comment_chars = [
  { pattern: /Dockerfile(\.|$)/i, char: "#" },
  { pattern: /\.(sh|bash|zsh|yml|yaml|rb|py|pl|r|conf|toml|ini)$/i, char: "#" },
  { pattern: /Makefile$/i,        char: "#" },
  { pattern: /\.(c|cpp|h|hpp|java|js|ts|cs|go|swift)$/i, char: "//" },
]

cnf.style_scheme = "molokai_edit"
cnf.color_adjustments.enabled = true
cnf.color_contrast = 1.0
cnf.color_brightness = 0.0
cnf.theme.cyberpunk_glow = true
# Strength of the cyberpunk theme's glows (blurred shadows): multiplies their
# opacity. 1.0 = as designed, 0.5 = half, 2.0 = double, 0 = no glow. The same
# value looks the same on every GTK (gui_theme.rb glow_scale corrects for
# GTK 4.16+ drawing them weaker).
cnf.theme.glow_strength = 1.0

