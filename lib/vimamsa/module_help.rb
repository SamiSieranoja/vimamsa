module Vimamsa
# Module help pages: modules/<name>/help.txt, a hyperplaintext page on how to
# set up and use the module. Read without loading the module's code, so they
# can be opened before the module is enabled:
#   help page "module/<name>"  (⟦help:module/notebook⟧, show_help_page)
#   help page "modules"        the list of them (Help ▸ Modules)
# The Help button of each module in Settings ▸ Preferences ▸ Modules shows the
# page too.

def module_help_file(name) = ppath("modules/#{name}/help.txt")

def module_names = Dir.glob(ppath("modules/*/")).map { |d| File.basename(d) }.sort

def module_help_names = module_names.select { |n| File.exist?(module_help_file(n)) }

# The module's <name>_info hash (modules/<name>/<name>_info.rb), {} without one
def module_info(name)
  f = ppath("modules/#{name}/#{name}_info.rb")
  load f if File.exist?(f) && !respond_to?("#{name}_info", true)
  respond_to?("#{name}_info", true) ? send("#{name}_info") : {}
end

def module_label(name)
  module_info(name)[:name] || name.split(/[_\-]/).map(&:capitalize).join(" ")
end

def module_enabled?(name) = cnf.modules.public_send(name).enabled? == true

# "module/<name>" of a module that has a page, else nil
def module_help_page_name(page)
  m = page.to_s.match(%r{\Amodule/([\w\-]+)\z})
  m && File.exist?(module_help_file(m[1])) ? m[1] : nil
end

def module_help_page?(page) = page == "modules" || !module_help_page_name(page).nil?

def module_status_line(name)
  if module_enabled?(name)
    "Status: enabled. All modules: ⟦help:modules⟧"
  else
    "Status: not enabled (Settings ▸ Preferences ▸ Modules). All modules: ⟦help:modules⟧"
  end
end

# The page's text: its title line, the status, then the rest
def module_help_text(name)
  title, rest = File.read(module_help_file(name)).split("\n", 2)
  "#{title}\n#{module_status_line(name)}\n\n#{rest}"
end

def module_help_index
  names = module_help_names
  w = names.map { |n| "⟦help:module/#{n}⟧".size }.max.to_i
  rows = names.map { |n|
    state = module_enabled?(n) ? "enabled" : "not enabled"
    "#{"⟦help:module/#{n}⟧".ljust(w)}  #{module_label(n)} (#{state})"
  }
  <<~TXT
    ❙Modules❙
    Optional parts of the editor. Each page tells what the module does, how to
    set it up and how to use it. Turn modules on and off in
    Settings ▸ Preferences ▸ Modules. Back: ⟦help:intro⟧

    #{rows.join("\n")}
  TXT
end
end # module Vimamsa
