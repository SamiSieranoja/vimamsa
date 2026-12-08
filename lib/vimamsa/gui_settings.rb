
module Vimamsa
SETTINGS_DEFS = [
  {
    :label => "Tab / Indent",
    :settings => [
      { :key => [:tab, :width], :label => "Tab width", :type => :int, :min => 1, :max => 16, :step => 1 },
      { :key => [:tab, :to_spaces_default], :label => "Use spaces instead of tabs (default)", :type => :bool },
      { :key => [:indent_based_on_last_line], :label => "Auto-indent based on last line", :type => :bool },
    ],
  },
  {
    :label => "Font",
    :settings => [
      { :key => [:font, :family], :label => "Font family", :type => :string },
      { :key => [:font, :size], :label => "Font size (pt)", :type => :int, :min => 4, :max => 72, :step => 1 },
    ],
  },
  {
    :label => "Appearance",
    :settings => [
      { :key => [:match, :highlight, :color], :label => "Search highlight color", :type => :string },
      { :key => [:help, :button_style], :label => "Buttons on help pages (e.g. the introduction)", :type => :select,
        :options => HELP_BUTTON_STYLES.keys },
      { :key => [:theme, :cyberpunk_glow], :label => "Cyberpunk glow theme (neon glow & shadows)", :type => :bool },
      { :key => [:kbd, :show_prev_action], :label => "Show previous action in toolbar", :type => :bool },
      { :key => [:style_scheme], :label => "Color scheme", :type => :select,
        :options => proc {
          ssm = GtkSource::StyleSchemeManager.new
          ssm.set_search_path(ssm.search_path << ppath("styles/"))
          ssm.scheme_ids.reject { |id| [VIMAMSA_OVERLAY_SCHEME_ID, VIMAMSA_CONTRAST_SCHEME_ID].include?(id) }.sort
        } },
      { :key => [:color_adjustments, :enabled], :label => "Enable color scheme contrast/brightness adjustments", :type => :bool },
      { :key => [:color_contrast],   :label => "Color scheme contrast (1.0 = original)",  :type => :float, :min => 0.5, :max => 2.0, :step => 0.05 },
      { :key => [:color_brightness], :label => "Color scheme brightness (0.0 = original)", :type => :float, :min => -0.5, :max => 0.5, :step => 0.01 },
    ],
  },
  {
    :label => "Behavior",
    :settings => [
      { :key => [:keybindings, :scheme], :label => "Keybinding scheme (requires restart)",
        :type => :select, :options => ["vimlike", "vim", "notepad"] },
      { :key => [:lsp, :enabled], :label => "Enable LSP (Language Server)", :type => :bool },
      { :key => [:experimental], :label => "Enable experimental features", :type => :bool },
      { :key => [:macro, :animation_delay], :label => "Macro animation delay (sec)", :type => :float, :min => 0.0, :max => 2.0, :step => 0.0001 },
      { :key => [:intro, :show_on_startup], :label => "Show the introduction page (Help ▸ Introduction) at the next start", :type => :bool },
      { :key => [:undo, :insert_one_step], :label => "Undo an Insert-mode session in one step (vim), even after pauses", :type => :bool },
      { :key => [:history, :enabled], :label => "Keep an edit history of each file (unsaved changes survive a crash)", :type => :bool },
      { :key => [:history, :location], :label => "Edit history: next to the file (.vimamsa/ in its folder) or in the data dir",
        :type => :select, :options => ["beside", "data_dir"] },
      { :key => [:history, :max_kb], :label => "Edit history size per file (KB, 0 = no limit)", :type => :int, :min => 0, :max => 100000, :step => 10 },
      { :key => [:paste, :cursor_at_start], :label => "Leave cursor at start of pasted text", :type => :bool },
      { :key => [:mouse, :drag_selection], :label => "Move selected text by dragging it with the mouse (off: pressing inside a selection starts a new one)", :type => :bool },
      { :key => [:file_format, :on_save],
        :label => "Saving files not in UTF-8 + LF (e.g. Latin-1, CRLF): ask / keep original format / convert to UTF-8 + LF",
        :type => :select, :options => ["ask", "keep", "convert"] },
    ],
  },
  {
    :label => "Autocomplete",
    :settings => [
      { :key => [:autocomplete, :enabled], :label => "Enable autocomplete", :type => :bool },
      { :key => [:autocomplete, :auto_trigger], :label => "Show popup while typing (off: manual key only)", :type => :bool },
      { :key => [:autocomplete, :min_chars], :label => "Min characters before auto popup", :type => :int, :min => 1, :max => 10, :step => 1 },
      { :key => [:autocomplete, :max_items], :label => "Max candidates in list", :type => :int, :min => 1, :max => 200, :step => 1 },
      { :key => [:autocomplete, :visible_items], :label => "Visible rows in popup", :type => :int, :min => 1, :max => 40, :step => 1 },
    ],
  },
  {
    :label => "Files",
    :settings => [
      { :key => ["search_dirs"], :label => "Search directories (one per line)", :type => :string_list },
    ],
  },
]

# Build the full settings definition list, appending a Modules section
# dynamically from whatever subdirectories exist in modules/.
def all_settings_defs
  # Build one settings entry per module found in modules/*/.
  # Each module may provide a <name>_info.rb file that defines <name>_info,
  # returning a hash with :name (display label) and :no_restart (bool).
  # Modules without an info file fall back to a capitalized directory name
  # and require a restart to activate.
  module_settings = Dir.glob(ppath("modules/*/")).sort.map do |mod_dir|
    mod_name = File.basename(mod_dir)
    info_file = File.join(mod_dir, "#{mod_name}_info.rb")
    load info_file if File.exist?(info_file)
    info_fn = "#{mod_name}_info"
    info = respond_to?(info_fn, true) ? send(info_fn) : {}
    label = info[:name] || mod_name.split(/[_\-]/).map(&:capitalize).join(" ")
    no_restart = info[:no_restart] || false
    restart_note = no_restart ? "" : " (requires restart)"
    help = File.exist?(module_help_file(mod_name)) ? "module/#{mod_name}" : nil
    { :key => [:modules, mod_name.to_sym, :enabled], :label => "#{label}#{restart_note}", :type => :bool, :no_restart => no_restart,
      :help => help }
  end
  return SETTINGS_DEFS unless module_settings.any?
  SETTINGS_DEFS + [{ :label => "Modules", :settings => module_settings }]
end

class SettingsDialog
  def initialize
    @widgets = {}
    @window = make_modal_window("Preferences")
    @window.default_width = 500

    outer = Gtk::Box.new(:vertical, 12)
    # outer.margin = 16
    @window.set_child(outer)

    notebook = Gtk::Notebook.new
    outer.append(notebook)

    all_settings_defs.each do |section|
      grid = Gtk::Grid.new
      grid.row_spacing = 10
      grid.column_spacing = 16
      grid.margin_top = 12
      grid.margin_bottom = 12
      grid.margin_start = 12
      grid.margin_end = 12

      grid_row = 0
      section[:settings].each do |s|
        label = Gtk::Label.new(s[:label])
        label.halign = :start
        label.hexpand = true

        if s[:type] == :string_list
          # Label spans both columns; editor on the next row spanning both columns
          grid.attach(label, 0, grid_row, 2, 1)
          grid_row += 1
          cur = get(s[:key])
          container, get_value = build_string_list_editor(cur.is_a?(Array) ? cur : [])
          @widgets[s[:key]] = { :widget => container, :type => s[:type], :get_value => get_value }
          grid.attach(container, 0, grid_row, 2, 1)
        else
          widget = make_widget(s)
          # Store prev_value so save_and_close can detect newly-enabled modules.
          @widgets[s[:key]] = { :widget => widget, :type => s[:type], :no_restart => s[:no_restart], :prev_value => cnf_get(s[:key]) }
          grid.attach(label, 0, grid_row, 1, 1)
          grid.attach(widget, 1, grid_row, 1, 1)
          if s[:help]
            page = s[:help]
            btn = Gtk::Button.new(:label => "Help")
            btn.valign = :center
            btn.signal_connect("clicked") { run_dialog_callback("module help") { show_help_window(page) } }
            grid.attach(btn, 2, grid_row, 1, 1)
          end
        end
        grid_row += 1
      end

      notebook.append_page(grid, Gtk::Label.new(section[:label]))
    end

    hbox = Gtk::Box.new(:horizontal, 8)
    hbox.halign = :end

    cancel_btn = Gtk::Button.new(:label => "Cancel")
    save_btn = Gtk::Button.new(:label => "Save")
    cancel_btn.signal_connect("clicked") { @window.destroy }
    save_btn.signal_connect("clicked") { save_and_close }

    hbox.append(cancel_btn)
    hbox.append(save_btn)
    outer.append(hbox)

    on_submit_escape(@window, escape: proc { @window.destroy })
  end

  # A help page (a module's, before it is enabled too) in a window over the
  # dialog, as plain text: the dialog is modal, so the page can't be opened
  # in the editor while it is up
  def show_help_window(page)
    w = make_modal_window(page.sub("module/", "Help: "))
    w.set_transient_for(@window)
    w.default_width = 640
    w.default_height = 560
    tv = Gtk::TextView.new
    tv.editable = false
    tv.wrap_mode = :word
    tv.monospace = true
    tv.left_margin = tv.right_margin = tv.top_margin = 12
    tv.buffer.text = help_page_text(page).delete("⦁❙")
    sw = Gtk::ScrolledWindow.new
    sw.set_child(tv)
    w.set_child(sw)
    on_submit_escape(w, escape: proc { w.destroy })
    w.present
    w
  end

  def make_widget(s)
    cur = cnf_get(s[:key])
    case s[:type]
    when :bool
      w = Gtk::Switch.new
      w.active = cur == true
      w.valign = :center
      w
    when :int
      adj = Gtk::Adjustment.new(cur.to_f, s[:min].to_f, s[:max].to_f, s[:step].to_f, s[:step].to_f * 5, 0.0)
      Gtk::SpinButton.new(adj, s[:step].to_f, 0)
    when :float
      adj = Gtk::Adjustment.new(cur.to_f, s[:min].to_f, s[:max].to_f, s[:step].to_f, s[:step].to_f * 5, 0.0)
      digits = s[:step].to_s.split(".").last.to_s.length
      digits = 2 if digits < 2
      Gtk::SpinButton.new(adj, s[:step].to_f, digits)
    when :string
      w = Gtk::Entry.new
      w.text = cur.to_s
      w
    when :select
      options = s[:options].is_a?(Proc) ? s[:options].call : s[:options]
      cur = cnf_get(s[:key]).to_s
      string_list = Gtk::StringList.new(options)
      w = Gtk::DropDown.new(string_list, nil)
      w.selected = [options.index(cur) || 0, 0].max
      w
    end
  end

  def build_string_list_editor(paths)
    store = Gtk::ListStore.new(String)
    paths.each { |p| store.append[0] = p }

    tv, sw = build_list_tree(store, ellipsize: Pango::EllipsizeMode::START,
                             single_click: false, hpolicy: :automatic)
    sw.set_size_request(-1, 120)
    sw.vexpand = true

    add_btn = Gtk::Button.new(label: "Add…")
    add_btn.signal_connect("clicked") do
      chooser = Gtk::FileChooserDialog.new(
        :title => "Select directory",
        :action => :select_folder,
        :buttons => [["Select", :accept], ["Cancel", :cancel]],
      )
      chooser.add_css_class("vma-dialog")
      chooser.set_transient_for(@window)
      chooser.modal = true
      chooser.signal_connect("response") do |dlg, resp|
        if resp == Gtk::ResponseType::ACCEPT
          iter = store.append
          iter[0] = dlg.file.path
        end
        dlg.destroy
      end
      chooser.show
    end

    remove_btn = Gtk::Button.new(label: "Remove")
    remove_btn.signal_connect("clicked") do
      sel = tv.selection.selected
      store.remove(sel) if sel
    end

    btn_box = Gtk::Box.new(:horizontal, 6)
    btn_box.append(add_btn)
    btn_box.append(remove_btn)

    container = Gtk::Box.new(:vertical, 4)
    container.vexpand = true
    container.append(sw)
    container.append(btn_box)

    get_value = proc {
      result = []
      store.each { |_m, _path, iter| result << iter[0] }
      result
    }

    [container, get_value]
  end

  def save_and_close
    @widgets.each do |key, info|
      val = case info[:type]
            when :bool        then info[:widget].active?
            when :int         then info[:widget].value.to_i
            when :float       then info[:widget].value.to_f
            when :string      then info[:widget].text
            when :string_list then info[:get_value].call
            when :select      then info[:widget].selected_item&.string
            end
      cnf_set(key, val) unless val.nil?
    end
    # Before save_settings_to_file: gui_refresh_colors re-reads every cnf color
    # and reloads the CSS providers live, and (via gui_refresh_theme) may flip
    # cnf.style_scheme to keep the buffer scheme in step with the theme toggle.
    gui_refresh_colors
    save_settings_to_file
    gui_refresh_font
    gui_refresh_style_scheme
    # Re-highlight color swatches after a color change, if the plugin is loaded.
    vma.gui.buffers.each_value { |v| v.highlight_colors if v.respond_to?(:highlight_colors) }
    activate_no_restart_modules
    @window.destroy
  end

  # For modules that support live activation (no_restart: true), apply enable
  # and disable transitions immediately without requiring a restart.
  # Modules that were already in the target state when the dialog opened are
  # skipped (prev_value matches new value), so we never double-init or double-disable.
  def activate_no_restart_modules
    @widgets.each do |key, info|
      next unless key.is_a?(Array) && key[0] == :modules && key[2] == :enabled
      next unless info[:no_restart]  # module requires restart — skip
      mod_name = key[1].to_s
      was_enabled = info[:prev_value]
      now_enabled = cnf_get(key)
      if !was_enabled && now_enabled
        # Toggled on: load the module file and call <name>_init.
        main_file = ppath("modules/#{mod_name}/#{mod_name}.rb")
        next unless File.exist?(main_file)
        load main_file
        init_fn = "#{mod_name}_init"
        vma.kbd.with_keywords(["module:#{mod_name}"]) { send(init_fn) } if respond_to?(init_fn, true)
      elsif was_enabled && !now_enabled
        # Toggled off: call <name>_disable to unregister actions and bindings.
        disable_fn = "#{mod_name}_disable"
        send(disable_fn) if respond_to?(disable_fn, true)
      end
    end
  end

  def run
    @window.show
  end
end

def show_settings_dialog
  SettingsDialog.new.run
end

VIMAMSA_OVERLAY_SCHEME_ID  = "vimamsa_overlay"
VIMAMSA_CONTRAST_SCHEME_ID = "vimamsa_contrast"

# ── Color utilities ────────────────────────────────────────────────────────────

def hex_to_rgb(hex)
  hex = hex.delete("#")
  hex = hex.chars.map { |c| c * 2 }.join if hex.length == 3
  [hex[0, 2].to_i(16), hex[2, 2].to_i(16), hex[4, 2].to_i(16)]
end

def rgb_to_hsl(r, g, b)
  r, g, b = r / 255.0, g / 255.0, b / 255.0
  max, min = [r, g, b].max, [r, g, b].min
  l = (max + min) / 2.0
  if max == min
    [0.0, 0.0, l]
  else
    d = max - min
    s = l > 0.5 ? d / (2.0 - max - min) : d / (max + min)
    h = case max
        when r then ((g - b) / d + (g < b ? 6 : 0)) / 6.0
        when g then ((b - r) / d + 2) / 6.0
        else        ((r - g) / d + 4) / 6.0
        end
    [h, s, l]
  end
end

def hsl_to_rgb(h, s, l)
  return Array.new(3, (l * 255).round) if s == 0
  q = l < 0.5 ? l * (1 + s) : l + s - l * s
  p = 2 * l - q
  [h + 1 / 3.0, h, h - 1 / 3.0].map do |t|
    t += 1 if t < 0; t -= 1 if t > 1
    v = if    t < 1 / 6.0 then p + (q - p) * 6 * t
         elsif t < 1 / 2.0 then q
         elsif t < 2 / 3.0 then p + (q - p) * (2 / 3.0 - t) * 6
         else p
         end
    (v * 255).round.clamp(0, 255)
  end
end

# Adjust contrast and brightness of a hex color.
# contrast: scales lightness around 0.5 (>1 increases separation, <1 reduces it).
# brightness: fixed lightness offset applied after contrast (-1.0..1.0, 0 = no change).
# Chroma is preserved by rescaling saturation to compensate for gamut narrowing at
# extreme lightness values, preventing warm colors from washing out.
def adjust_hex_color(hex, contrast, brightness)
  r, g, b = hex_to_rgb(hex)
  h, s, l = rgb_to_hsl(r, g, b)
  new_l = (0.5 + (l - 0.5) * contrast + brightness).clamp(0.0, 1.0)
  old_chroma = s * [l, 1.0 - l].min * 2.0
  max_new_chroma = [new_l, 1.0 - new_l].min * 2.0
  new_s = max_new_chroma > 0 ? [old_chroma / max_new_chroma, 1.0].min : 0.0
  nr, ng, nb = hsl_to_rgb(h, new_s, new_l)
  "#%02X%02X%02X" % [nr, ng, nb]
end

# ── Scheme XML processing ──────────────────────────────────────────────────────

# Find the XML file on disk for a given scheme id.
def find_scheme_xml_path(scheme_id)
  user_styles_dir = get_dot_path("styles")
  ssm = GtkSource::StyleSchemeManager.new
  ssm.set_search_path(ssm.search_path << ppath("styles/") << user_styles_dir)
  ssm.search_path.each do |dir|
    next unless Dir.exist?(dir)
    Dir[File.join(dir, "*.xml")].each do |f|
      return f if File.read(f).include?("id=\"#{scheme_id}\"")
    rescue StandardError
    end
  end
  nil
end

# Apply contrast and brightness to every hex color value in an XML string.
def apply_contrast_to_xml(xml, contrast, brightness)
  xml.gsub(/#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3}\b/) do |hex|
    adjust_hex_color(hex, contrast, brightness)
  end
end

# If contrast != 1.0, generate a contrast-adjusted copy of base_scheme_id and
# return its scheme id. Otherwise return base_scheme_id unchanged.
def apply_contrast_transformation(base_scheme_id, contrast, brightness)
  return base_scheme_id if contrast == 1.0 && brightness == 0.0
  xml_path = find_scheme_xml_path(base_scheme_id)
  return base_scheme_id if xml_path.nil?

  adjusted = apply_contrast_to_xml(IO.read(xml_path), contrast, brightness)
  adjusted = adjusted.sub(/(<style-scheme\b[^>]*)id="[^"]*"/, "\\1id=\"#{VIMAMSA_CONTRAST_SCHEME_ID}\"")
  adjusted = adjusted.sub(/(<style-scheme\b[^>]*)name="[^"]*"/, "\\1name=\"#{VIMAMSA_CONTRAST_SCHEME_ID}\"")
  adjusted = adjusted.sub(/\s*parent-scheme="[^"]*"/, "")  # avoid inheritance chains
  user_styles_dir = get_dot_path("styles")
  FileUtils.mkdir_p(user_styles_dir)
  IO.write(File.join(user_styles_dir, "_vimamsa_contrast.xml"), adjusted)
  VIMAMSA_CONTRAST_SCHEME_ID
end

# ── Overlay scheme ─────────────────────────────────────────────────────────────

# Return foreground attribute XML fragment for a style name from a scheme object.
# Falls back to default_fg if the scheme doesn't define it.
def style_fg_attr(sty, style_name, default_fg = nil)
  fg = sty&.get_style(style_name)&.foreground
  fg = default_fg if fg.nil? || fg.empty?
  fg ? " foreground=\"#{fg}\"" : ""
end

# Markup styles used by markdown.lang (and rst, asciidoc, ...). def.lang gives
# them no fallback, so a scheme that doesn't define them draws headings, code
# and links as plain text. Each is
#   name => [attributes, styles to take the foreground from (first one set)]
MARKUP_OVERLAY_STYLES = {
  "def:heading" => ['bold="true"', ["def:heading1", "def:keyword"]],
  "def:strong-emphasis" => ['bold="true"', []],
  "def:emphasis" => ['italic="true"', []],
  "def:inline-code" => ["", ["def:string"]],
  "def:preformatted-section" => ["", ["def:string"]],
  "def:link-text" => ['underline="low"', ["def:hyperlink"]],
  "def:link-destination" => ["", ["def:comment"]],
  "def:link-symbol" => ["", ["def:comment"]],
  "def:list-marker" => ['bold="true"', ["def:statement", "def:keyword"]],
  "def:thematic-break" => ["", ["def:comment"]],
}

# <style> lines for the MARKUP_OVERLAY_STYLES the parent scheme lacks. Styles
# the parent defines (all stock GtkSourceView schemes do) are left alone.
def markup_overlay_styles(parent_sty)
  MARKUP_OVERLAY_STYLES.filter_map { |name, (attrs, from)|
    next if parent_sty&.get_style(name)
    fg = from.lazy.map { |f| parent_sty&.get_style(f)&.foreground }.find { |c| c && !c.empty? }
    fg = "#4FC3F7" if fg.nil? && name == "def:link-text"
    a = [attrs, fg && "foreground=\"#{fg}\""].reject { |x| x.nil? || x.empty? }.join(" ")
    "  <style name=\"#{name}\" #{a}/>"
  }.join("\n    ")
end

# Generate a GtkSourceView style scheme that inherits from base_scheme_id
# (optionally contrast-adjusted) and overlays Vimamsa-specific heading/
# hyperlink styles on top. Written to styles/_vimamsa_overlay.xml.
# Foreground colors are read from the parent scheme so they are preserved.
def generate_vimamsa_overlay(base_scheme_id)
  adjustments_enabled = cnf_get([:color_adjustments, :enabled]) != false
  parent_id = base_scheme_id
  if adjustments_enabled
    contrast   = (cnf_get([:color_contrast])   || 1.0).to_f
    brightness = (cnf_get([:color_brightness]) || 0.0).to_f
    parent_id  = apply_contrast_transformation(base_scheme_id, contrast, brightness)
  end

  # Load the parent scheme to read existing foreground colors for headings/links
  user_styles_dir = get_dot_path("styles")
  ssm = GtkSource::StyleSchemeManager.new
  ssm.set_search_path(ssm.search_path << ppath("styles/") << user_styles_dir)
  parent_sty = ssm.get_scheme(parent_id)

  xml = <<~XML
    <?xml version="1.0"?>
    <style-scheme id="#{VIMAMSA_OVERLAY_SCHEME_ID}" name="#{VIMAMSA_OVERLAY_SCHEME_ID}" version="1.0" parent-scheme="#{parent_id}">
      <style name="def:title"     scale="2.0"   bold="true"#{style_fg_attr(parent_sty, "def:title")}/>
      <style name="def:hyperlink" bold="true"#{style_fg_attr(parent_sty, "def:hyperlink", "#4FC3F7")}/>
      <style name="def:heading0"  scale="2.0"   bold="true"#{style_fg_attr(parent_sty, "def:heading0")} underline="low"/>
      <style name="def:heading1"  scale="1.75"  bold="true"#{style_fg_attr(parent_sty, "def:heading1")}  underline="low"/>
      <style name="def:heading2"  scale="1.5"   bold="true"#{style_fg_attr(parent_sty, "def:heading2")}  underline="low"/>
      <style name="def:heading3"  scale="1.25"  bold="true"#{style_fg_attr(parent_sty, "def:heading3")}/>
      <style name="def:heading4"  scale="1.175" bold="true"#{style_fg_attr(parent_sty, "def:heading4")}/>
      <style name="def:heading5"  scale="1.1"   bold="true"#{style_fg_attr(parent_sty, "def:heading5")}/>
      <style name="def:heading6"  scale="1.0"   bold="true"#{style_fg_attr(parent_sty, "def:heading6")}/>
      <style name="def:bold"      bold="true"/>
    #{markup_overlay_styles(parent_sty)}
    </style-scheme>
  XML
  FileUtils.mkdir_p(user_styles_dir)
  IO.write(File.join(user_styles_dir, "_vimamsa_overlay.xml"), xml)
end

# Build a StyleSchemeManager with the project styles dir appended,
# apply the overlay on top of the user's chosen base scheme,
# and return the overlay scheme object.
def load_vimamsa_scheme
  base_id = cnf.style_scheme! || "molokai_edit"
  generate_vimamsa_overlay(base_id)
  user_styles_dir = get_dot_path("styles")
  ssm = GtkSource::StyleSchemeManager.new
  ssm.set_search_path(ssm.search_path << ppath("styles/") << user_styles_dir)
  ssm.get_scheme(VIMAMSA_OVERLAY_SCHEME_ID)
end

# Returns true if the given GtkSource::StyleScheme has a light background.
# Reads the background color of the "text" style and computes relative luminance.
def scheme_is_light?(sty)
  text_style = sty.get_style("text")
  return false if text_style.nil?
  bg = text_style.background
  return false if bg.nil? || !bg.start_with?("#")
  hex = bg.delete("#")
  hex = hex.chars.map { |c| c * 2 }.join if hex.length == 3
  return false unless hex.length == 6
  r = hex[0, 2].to_i(16) / 255.0
  g = hex[2, 2].to_i(16) / 255.0
  b = hex[4, 2].to_i(16) / 255.0
  luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
  luminance > 0.5
end

# Apply dark/light GTK preference to match the given style scheme.
def gui_apply_color_mode(sty)
  light = scheme_is_light?(sty)
  Gtk::Settings.default.gtk_application_prefer_dark_theme = !light
  $vmag.scheme_is_light = light if $vmag
end

def gui_refresh_style_scheme
  return unless $vmag
  sty = load_vimamsa_scheme
  return if sty.nil?
  gui_apply_color_mode(sty)
  for _k, view in $vmag.buffers
    view.buffer.style_scheme = sty
  end
end

def gui_refresh_font
  return unless $vmag
  provider = Gtk::CssProvider.new
  provider.load(data: "textview { font-family: #{get(cnf.font.family)}; font-size: #{get(cnf.font.size)}pt; }")
  vma.gui.buffers.each_value do |view|
    next if view.nil?
    view.style_context.add_provider(provider)
    view.update_bottom_margin
  end
end
end # module Vimamsa
