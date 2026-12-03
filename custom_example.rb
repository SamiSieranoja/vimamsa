# Examples for customization

# Extract unique words
# c = Converter.new(lambda { |x| h = {}; x.split(/\s+/).each { |y| h[y] = 1 }; h.keys.join(" ") }, :lambda, :uniqwords)


# Eval selected text as ruby code (e.g. use as calculator):
# bindkey "V , e", "sel.convert.eval"
# syntax: bindkey "mode key1 key2 ...", "action.id"

# Execute in new gnome-terminal tab
# bindkey "C , , t", "term.run.line"   # needs the Terminal module

# Actions have dotted ids, from general to specific: "move.word.next",
# "buf.save", "sel.copy" (Search for Actions, [C] , , s, lists them). Bind one
# by its id, or with the a.… form, which reports a typo when the binding is made:
# bindkey "C , i w", a.move.word.next
# Run one from here or from the command line (:) with a trailing "!":
# a.buf.save!
# Your own actions: use the "custom." namespace, as below.

# Settings are cnf.* values (the Settings dialog writes them to settings.rb):
# cnf.tab.width = 4

# Open this file every time the program starts
# cnf.startup_file = "~/Documents/startup.txt"





def insert_date()
  # $buffer.insert_txt("#{DateTime.now().strftime("==========\n%Y-%m-%d")}\n")
  vma.buf.insert_txt("#{DateTime.now().strftime("%Y-%m-%d")}\n")
end

bindkey "C , i d", proc { insert_date }


def collect_c_header()
  # Matches e.g.:
  # static void funcname(parameters)
  s = buf.scan(/^(
  ([\w\*\:&]+\s*){1,3}
  [\*?\w\:&]+
  \(
     ([^\)]|\n)*?
  \)
  )
  /x
  ).collect { |x| x[0] + ";" }.join("\n")
  buf.insert_txt(s)
end

reg_act("custom.c_header", proc { collect_c_header }, "Collect function definitions for c header file")

# Extract all numbers from txt selection
c = Converter.new(lambda { |x| x.scan(/([\+\-]?\d+(\.\d+)?)/).collect { |x| x[0] }.join(" ") }, :lambda, :getnums)
# (action sel.convert.getnums; in the action search, e.g. "conv getnum")


def insert_lorem_ipsum()
  lorem_ipsum = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum.

Curabitur pretium tincidunt lacus. Nulla gravida orci a odio. Nullam varius, turpis et commodo pharetra, est eros bibendum elit, nec luctus magna felis sollicitudin mauris. Integer in mauris eu nibh euismod gravida. Duis ac tellus et risus vulputate vehicula. Donec lobortis risus a elit. Etiam tempor. Ut ullamcorper, ligula eu tempor congue, eros est euismod turpis, id tincidunt sapien risus a quam. Maecenas fermentum consequat mi. Donec fermentum. Pellentesque malesuada nulla a mi. Duis sapien sem, aliquet nec, commodo eget, consequat quis, neque. Aliquam faucibus, elit ut dictum aliquet, felis nisl adipiscing sapien, sed malesuada diam lacus eget erat. Cras mollis scelerisque nunc. Nullam arcu. Aliquam consequat. Curabitur augue lorem, dapibus quis, laoreet et, pretium ac, nisi. Aenean magna nisl, mollis quis, molestie eu, feugiat in, orci. In hac habitasse platea dictumst."

  # Insert to current position
  vma.buf.insert_txt(lorem_ipsum)
end

# Find with action search ([C] , , s) 
reg_act("custom.lorem_ipsum", proc { insert_lorem_ipsum }, "Insert lorem ipsum")

def open_mtg(urlpref = nil)
  require "uri"
  cardname = if vma.buf.visual_mode?
    vma.buf.get_current_selection.strip
  else
    l = vma.buf.get_current_line.strip
    m = l.match(/(\w[\w\'\-\,\s]+)/)
    m ? m[0].strip : nil
  end
  return if cardname.nil? || cardname.empty?
  u = URI.encode_www_form_component(cardname)
  message(u)
  url = urlpref ? urlpref + u : "https://gatherer.wizards.com/Pages/Card/Details.aspx?name=#{u}"
  open_url(url)
end

# reg_act("custom.mtg", proc { open_mtg }, "open mtg card info")
# bindkey "VC , , m", "custom.mtg"
# Try on this line (keys ", , m" in command or visual mode):
# Restless Cottage

# The introduction page (Help ▸ Introduction) is shown at start once. To show
# it at every start:
# cnf.intro.show_on_startup = true

# Primitive support for LSP (not well tested)
# To enable LSP:
# cnf.lsp.enabled = true

# solargraph (Ruby):
# cnf.lsp.server.solargraph = { name: "solargraph", command: "solargraph stdio", type: "stdio" }
# cnf.lsp.server.solargraph.languages = ["ruby"]

# ruby-lsp (Ruby):
# The AppImage puts its own ruby-lsp on PATH. "bundle exec" only works when
# the editor's current directory (or a parent) has a Gemfile; started from
# anywhere else it fails ("Could not locate Gemfile") for every Ruby buffer.
# cnf.lsp.server.ruby_lsp = { name: "ruby-lsp",
#   command: ENV["APPIMAGE"] ? "ruby-lsp" : "bundle exec ruby-lsp", type: "stdio" }
# cnf.lsp.server.ruby_lsp.languages = ["ruby"]


# cnf.lsp.server.clangd = { name: "clangd", command: "clangd --offset-encoding=utf-8", type: "stdio" }
# cnf.lsp.server.clangd.languages = ["c", "cpp"]

# Autocomplete (word completion popup in insert mode). Disabled by default.
# Candidates come from words in open buffers, plus the LSP server when
# cnf.lsp.enabled and a server is configured for the file's language.
# Enable it and (optionally) tune the defaults shown:
# cnf.autocomplete.enabled = true
# cnf.autocomplete.auto_trigger = true  # popup while typing (false: ctrl-space/ctrl-h only)
# cnf.autocomplete.min_chars = 2        # typed chars before the popup opens
# cnf.autocomplete.max_items = 50       # candidates kept in the list
# cnf.autocomplete.visible_items = 10   # popup rows before scrolling
# cnf.autocomplete.lsp.enabled = true
# cnf.autocomplete.lsp.debounce = 0.15  # seconds before asking the server

# Uncomment this if you don't want to see the state trail of previous action
# on top right corner:
# cnf.kbd.show_prev_action = false

# Add comment character rule for a file type not detected automatically:
# cnf.comment_chars! << { pattern: /\.lua$/, char: "--" }

# Second phase of this file. Everything above runs early during startup, before
# the file selector, grep and the modules are initialized, so that the cnf.*
# settings above are visible to them. Their keyboard modes (e.g. "fexp" for the
# file selector, "grep") do not exist yet at that point: bindings for those go
# here, in a function that is called after everything has been loaded.
# def hook_custom_after_init
#   bindkey "fexp , x", "custom.my_file_action"
# end

