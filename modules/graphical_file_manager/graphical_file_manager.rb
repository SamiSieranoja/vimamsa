require "fileutils"
require "open3"
require "set"

module Vimamsa
module GraphicalFileManager
  PREVIEW_MAX_BYTES = 64 * 1024
  PREVIEW_MAX_LINES = 200

  Entry = Struct.new(:path, :name, :kind, :size, :mtime, :git_status,
                     :hidden, :symlink, keyword_init: true)

  class DirectoryModel
    def entries(directory, show_hidden: false)
      dir = File.expand_path(directory)
      tracked = git_tracked_names(dir)
      list = Dir.children(dir).filter_map do |name|
        next if !show_hidden && name.start_with?(".")
        path = File.join(dir, name)
        begin
          stat = File.lstat(path)
          # A symlink takes the kind of its target, so links to directories
          # can be entered; only a dangling link stays :symlink.
          kind = if stat.symlink?
                   File.directory?(path) ? :directory : (File.exist?(path) ? :file : :symlink)
                 else
                   stat.directory? ? :directory : :file
                 end
          Entry.new(path: path, name: name, kind: kind, size: stat.size,
                    mtime: stat.mtime, git_status: git_status(name, tracked),
                    hidden: name.start_with?("."), symlink: stat.symlink?)
        rescue SystemCallError
          nil
        end
      end
      list.sort_by { |e| [e.kind == :directory ? 0 : 1, e.name.downcase, e.name] }
    end

    private

    def git_tracked_names(dir)
      out, _err, status = Open3.capture3("git", "-C", dir, "ls-files", "-z", "--", ".")
      return nil unless status.success?
      out.force_encoding("UTF-8").split("\0").map { |x| x.split("/", 2)[0] }.to_set
    rescue SystemCallError
      nil
    end

    def git_status(name, tracked)
      return nil if tracked.nil?
      tracked.include?(name) ? "tracked" : "untracked"
    end
  end

  class Browser
    COL_NAME = 0
    COL_SIZE = 1
    COL_MTIME = 2
    COL_GIT = 3
    COL_PATH = 4
    COL_KIND = 5
    COL_EJ = 6
    EJ_CHARS = "ASDFJKLGHQWERUIOPTYZXCVBNM".chars.freeze

    attr_reader :directory, :entries, :marked

    def initialize(directory = nil)
      @model = DirectoryModel.new
      current_file = vma.buf&.fname
      if directory.nil? && current_file && !current_file.empty? && File.file?(current_file)
        @directory = File.dirname(File.expand_path(current_file))
        @initial_path = File.expand_path(current_file)
      else
        @directory = File.expand_path(directory || buflist.get_last_dir || Dir.pwd)
      end
      @entries = []
      @entries_by_path = {}
      @marked = Set.new
      @show_hidden = false
      @sort = :name
      @visual_anchor = nil
      @visual_active = false
      @cursor_index = 0
      # Cut/copied files survive closing the manager, to paste after reopening it
      @cut_paths, @copied_paths = GraphicalFileManager.file_clipboard
      @search_mode = false
      build_widget
      load_directory(@directory)
    end

    def run
      @tool_handle = vma.gui.show_editor_tool("graphical_file_manager", @root,
                                              focus: @tree, key_target: self)
      unless @tool_handle
        message("Another editor tool is already open")
        return nil
      end
      @tool_handle.on_close do
        leave_key_mode
        GraphicalFileManager.browser_closed(self) unless @putting_aside
      end
      enter_key_mode
      self
    end

    def close
      leave_key_mode
      @tool_handle&.close(reason: :action)
      @tool_handle = nil
    end

    def shown?
      !@tool_handle.nil?
    end

    # Hide, keeping the state, like leaving a buffer: tab (buf.switch.last)
    # in the buffer shown next brings the file manager back.
    def put_aside
      leave_key_mode
      @putting_aside = true
      @tool_handle&.close(reason: :action)
      @tool_handle = nil
      vma.gui.suspend_editor_tool(proc { GraphicalFileManager.resume(self) })
    ensure
      @putting_aside = false
    end

    def load_directory(path, select: nil)
      dir = File.expand_path(path)
      @entries = @model.entries(dir, show_hidden: @show_hidden)
      @entries_by_path = @entries.to_h { |e| [e.path, e] }
      @initial_path = select if select
      # A filter typed for one directory rarely fits the next one.
      @search.text = "" if dir != @directory
      @directory = dir
      @marked.clear
      clear_visual
      @path_label.text = dir
      apply_filter
      initial_index = @visible_entries.index { |entry| entry.path == @initial_path } || 0
      @initial_path = nil
      select_index(initial_index)
      update_status
    rescue SystemCallError => e
      message("Graphical file manager: #{e.message}")
    end

    def current_entry
      @visible_entries&.[](current_index)
    end

    def target_entries
      paths = if @marked.any?
                @marked.to_a
              elsif @visual_active && @visual_anchor
                a, b = [@visual_anchor, current_index].minmax
                @visible_entries[a..b].to_a.map(&:path)
              else
                [current_entry&.path].compact
              end
      paths.filter_map { |path| @entries_by_path[path] }
    end

    private

    def build_widget
      @root = Gtk::Box.new(:vertical, 8)
      @root.margin = 10

      header = Gtk::Box.new(:horizontal, 8)
      up = Gtk::Button.new(label: "Up")
      up.signal_connect("clicked") { parent_directory }
      @path_label = Gtk::Label.new
      @path_label.xalign = 0
      @path_label.hexpand = true
      @search = Gtk::SearchEntry.new
      @search.placeholder_text = "Filter files"
      @search.signal_connect("search-changed") { apply_filter }
      search_focus = Gtk::EventControllerFocus.new
      search_focus.signal_connect("enter") { @search_mode = true }
      search_focus.signal_connect("leave") { @search_mode = false }
      @search.add_controller(search_focus)
      @hidden_toggle = Gtk::CheckButton.new
      @hidden_toggle.label = "Hidden"
      @hidden_toggle.signal_connect("toggled") do
        @show_hidden = @hidden_toggle.active?
        refresh
      end
      @preview_toggle = Gtk::ToggleButton.new
      @preview_toggle.label = "Preview"
      @preview_toggle.signal_connect("toggled") { toggle_preview(@preview_toggle.active?) }
      help = Gtk::Button.new(label: "?")
      help.signal_connect("clicked") { show_help }
      header.append(up)
      header.append(@path_label)
      header.append(@search)
      header.append(@hidden_toggle)
      header.append(@preview_toggle)
      header.append(help)
      @root.append(header)
      guide = key_summary
      @root.append(guide)

      body = Gtk::Box.new(:horizontal, 8)
      body.vexpand = true
      @root.append(body)

      @store = Gtk::ListStore.new(String, String, String, String, String, String, String)
      @tree = Gtk::TreeView.new(@store)
      @tree.headers_visible = true
      @tree.activate_on_single_click = false
      jump_renderer = Gtk::CellRendererText.new
      @jump_column = Gtk::TreeViewColumn.new("", jump_renderer, "markup" => COL_EJ)
      @jump_column.visible = true
      @tree.append_column(@jump_column)
      add_column("Name", COL_NAME, true)
      add_column("Size", COL_SIZE, false)
      add_column("Modified", COL_MTIME, false)
      add_column("Git", COL_GIT, false)
      @tree.signal_connect("row-activated") { activate_current }
      @tree.selection.signal_connect("changed") do
        # Gtk::TreeSelection#selected is valid only in single-selection mode.
        # Keyboard Visual navigation updates @cursor_index before selecting
        # its native multi-row range.
        iter = @visual_active ? nil : @tree.selection.selected
        @cursor_index = @store.get_path(iter).to_s.to_i if iter
        # An exception escaping this GTK handler would quit the editor.
        run_dialog_callback("gfile selection") do
          update_preview if @preview_toggle.active?
          update_status
        end
      end
      list_scroll = Gtk::ScrolledWindow.new
      list_scroll.hexpand = true
      list_scroll.vexpand = true
      list_scroll.set_child(@tree)
      body.append(list_scroll)

      @preview = Gtk::TextView.new
      @preview.editable = false
      @preview.cursor_visible = false
      @preview.monospace = true
      @preview.wrap_mode = :none
      @preview_scroll = Gtk::ScrolledWindow.new
      @preview_scroll.hexpand = true
      @preview_scroll.vexpand = true
      @preview_scroll.set_child(@preview)
      @preview_picture = Gtk::Picture.new
      @preview_picture.can_shrink = true
      @preview_picture.content_fit = :contain if @preview_picture.respond_to?(:content_fit=)
      @preview_picture.hexpand = true
      @preview_picture.vexpand = true
      @preview_picture.visible = false
      @preview_pane = Gtk::Box.new(:vertical, 4)
      @preview_pane.hexpand = true
      @preview_pane.append(@preview_scroll)
      @preview_pane.append(@preview_picture)
      @preview_pane.visible = false
      body.append(@preview_pane)

      @status = Gtk::Label.new
      @status.xalign = 0
      @root.append(@status)

      apply_editor_theme(@root, body, list_scroll, @tree,
                         @preview_scroll, @preview, @status, guide)
    end

    def apply_editor_theme(*widgets)
      scheme = vma.buf&.view&.buffer&.style_scheme
      style = scheme&.get_style("text")
      selection = scheme&.get_style("selection")
      background = style&.background || "#000000"
      foreground = style&.foreground || "#ffffff"
      selection_background = selection&.background || theme_color(:badge_bg)
      selection_foreground = selection&.foreground || theme_color(:selection_fg)
      @theme_css = Gtk::CssProvider.new
      @theme_css_data = <<~CSS
        .gfile-view {
          background-color: #{background};
          color: #{foreground};
        }
        treeview.gfile-view:selected,
        treeview.gfile-view:selected:focus,
        treeview.gfile-view row:selected,
        treeview.gfile-view row:selected:focus {
          background-color: #{selection_background};
          color: #{selection_foreground};
        }
      CSS
      @theme_css.load(data: @theme_css_data)
      widgets.compact.each do |widget|
        widget.add_css_class("gfile-view")
        widget.style_context.add_provider(@theme_css,
                                          Gtk::StyleProvider::PRIORITY_APPLICATION)
      end
    end

    KEY_SUMMARY = [
      [["j/k", "move"], ["h", "up dir"], ["l", "open"], ["s", "jump"],
       ["v", "visual"], ["m", "mark"], ["/", "search"], ["f", "filter"], ["?", "help"]],
      [["a", "actions"], ["r", "rename"], ["yy", "copy"], ["p", "paste"], [".", "hidden"],
       ["o", "order"], ["G/gg", "end/top"], ["R", "refresh"], ["esc", "close"]],
    ].freeze

    # Two rows of the most used keys, like nano's shortcut bar.
    def key_summary
      grid = Gtk::Grid.new
      grid.column_spacing = 14
      grid.row_spacing = 2
      KEY_SUMMARY.each_with_index do |row, r|
        row.each_with_index do |(key, desc), c|
          label = Gtk::Label.new
          label.xalign = 0
          label.markup = "<b>#{CGI.escapeHTML(key)}</b> #{CGI.escapeHTML(desc)}"
          grid.attach(label, c, r, 1, 1)
        end
      end
      grid
    end

    def add_column(title, id, expand)
      renderer = Gtk::CellRendererText.new
      column = Gtk::TreeViewColumn.new(title, renderer, "text" => id)
      column.expand = expand
      @tree.append_column(column)
    end

    # Keys are matched by the key binding tree, in mode "gfile" (KEY_ACTIONS).
    # Only the filter entry reads keys itself: false lets GTK give them to it.
    def handle_key(key)
      if @search_mode
        return false unless %w[esc enter].include?(key)
        @search_mode = false
        @tree.grab_focus
        return true
      end
      enter_key_mode
      # With a selection (visual range or marks) one y copies it; yy is for
      # the single current entry, as in a buffer.
      if key == "y" && (@visual_active || @marked.any?) && !@easy_jump_targets
        yank_paths
        return true
      end
      vma.kbd.match_key_conf(key, nil, :key_press)
      true
    end
    public :handle_key

    # The gfile.* actions act on the browser that last got a key
    def enter_key_mode
      GraphicalFileManager.key_target = self
      return if vma.kbd.get_mode == :gfile
      @prev_mode_stack = vma.kbd.default_mode_stack.dup
      vma.kbd.set_mode(:gfile)
    end

    def leave_key_mode
      easy_jump_cancel
      GraphicalFileManager.key_target = nil if GraphicalFileManager.key_target.equal?(self)
      stack = @prev_mode_stack
      @prev_mode_stack = nil
      return unless stack && vma.kbd.get_mode == :gfile
      vma.kbd.set_mode_stack(stack)
      vma.kbd.__set_mode(stack[-1])
    end

    # esc: leave visual mode, or close
    def escape
      return close unless @visual_active
      index = current_index
      clear_visual
      rebuild_store
      select_index(index)
      update_status
    end

    def select_last
      select_index(@visible_entries.size - 1)
    end

    def flip_preview
      @preview_toggle.active = !@preview_toggle.active?
    end

    def flip_hidden
      @hidden_toggle.active = !@hidden_toggle.active?
    end

    def start_filter
      @search_mode = true
      @search.grab_focus
    end

    # Like / in a buffer: jump to the next entry whose name contains the
    # text (case-insensitive unless it has an uppercase letter); n/N repeat.
    def start_search
      OneInputAction.new(nil, "", "Search:", "search", proc { |text| search_entries(text) }).run
    end

    def search_entries(text)
      text = text.to_s
      return if text.empty?
      @search_regex = Regexp.new(Regexp.escape(text), text.match?(/\p{Upper}/) ? nil : Regexp::IGNORECASE)
      search_jump(1)
    end

    # Jump to the next (direction 1) or previous (-1) match, wrapping around.
    def search_jump(direction)
      return message("Graphical file manager: no search") unless @search_regex
      count = @visible_entries.size
      step = (1..count).map { |i| (current_index + direction * i) % count }
      index = step.find { |i| @visible_entries[i].name.match?(@search_regex) }
      return message("Graphical file manager: no match for #{@search_regex.source}") unless index
      select_index(index)
      update_status
    end

    def apply_filter
      selected_path = current_entry&.path
      # The visual anchor is an index into the old list.
      clear_visual
      q = @search.text.to_s.downcase
      @visible_entries = @entries.select { |e| q.empty? || e.name.downcase.include?(q) }
      @visible_entries = sort_entries(@visible_entries)
      rebuild_store
      idx = @visible_entries.index { |e| e.path == selected_path } || 0
      select_index(idx)
      update_status
    end

    def sort_entries(entries)
      entries.sort_by do |e|
        group = e.kind == :directory ? 0 : 1
        value = case @sort
                when :mtime then -e.mtime.to_f
                when :size then -e.size.to_i
                when :git then [git_sort_rank(e.git_status), e.name.downcase]
                else e.name.downcase
                end
        [group, value, e.name]
      end
    end

    def git_sort_rank(status)
      { "untracked" => 0, "tracked" => 1, nil => 2, "" => 2 }.fetch(status, 1)
    end

    # Clearing the store resets the view's scroll position, so when the row
    # count is unchanged (marks, visual range, jump labels) the rows are
    # rewritten in place and the view stays still.
    def rebuild_store
      in_place = @store.iter_n_children(nil) == @visible_entries.size
      @store.clear unless in_place
      iter = in_place ? @store.iter_first : nil
      @visible_entries.each_with_index do |entry, i|
        if in_place
          iter.next! unless i.zero?
        else
          iter = @store.append
        end
        jump_label = @easy_jump_labels&.[](entry.path)
        marker = if @marked.include?(entry.path)
                   "✓ "
                 elsif visual_index?(i)
                   "▸ "
                 else
                   ""
                 end
        icon = entry.kind == :directory ? "📁 " : ""
        iter.set_values([
          "#{marker}#{icon}#{entry.name}",
          entry.kind == :directory ? "" : human_size(entry.size),
          entry.mtime.strftime("%Y-%m-%d %H:%M"),
          entry.git_status.to_s,
          entry.path,
          entry.kind.to_s,
          easy_jump_markup(jump_label),
        ])
      end
    end

    def easy_jump_markup(label)
      return nil if label.nil?
      escaped = CGI.escapeHTML(label)
      "<span foreground='#ff0000' weight='bold'>#{escaped}</span>"
    end

    def current_index
      @cursor_index || 0
    end

    def select_index(index)
      return if @visible_entries.empty?
      index = index.clamp(0, @visible_entries.size - 1)
      @cursor_index = index
      rebuild_store if @visual_active
      path = Gtk::TreePath.new(index.to_s)
      iter = @store.get_iter(path)
      @tree.set_cursor(path, @tree.columns.first, false)
      if @visual_active && @visual_anchor
        anchor_path = Gtk::TreePath.new(@visual_anchor.to_s)
        @tree.selection.unselect_all
        @tree.selection.select_range(anchor_path, path)
      else
        @tree.selection.select_iter(iter)
      end
      @tree.scroll_to_cell(path, nil, false, 0.0, 0.0)
      update_preview if @preview_toggle.active?
    end

    def move(delta)
      select_index(current_index + delta)
    end

    def parent_directory
      parent = File.dirname(@directory)
      load_directory(parent, select: @directory) if parent != @directory
    end

    def activate_current
      entry = current_entry
      return unless entry
      return open_entries(target_entries) if @visual_active
      activate_entry(entry)
    end

    # Open several entries at once: text files in the editor, other files
    # with the default program. Directories are skipped, since only one of
    # them could be entered.
    def open_entries(entries)
      return activate_entry(entries.first) if entries.size == 1
      opened_text_file = false
      entries.each do |selected|
        next if selected.kind == :directory
        if file_is_text_file(selected.path)
          jump_to_file(selected.path)
          opened_text_file = true
        else
          launch_external(selected.path)
        end
      end
      put_aside if opened_text_file
    end

    def activate_entry(entry)
      if entry.kind == :directory
        load_directory(entry.path)
      elsif entry.kind == :symlink
        message("Graphical file manager: #{entry.name} is a broken link")
      elsif file_is_text_file(entry.path)
        jump_to_file(entry.path)
        put_aside
      else
        launch_external(entry.path)
      end
    end

    # xdg-open can block until the program exits; don't freeze the GUI.
    def launch_external(path)
      Process.detach(Process.spawn("xdg-open", path, %i[out err] => File::NULL))
    rescue SystemCallError => e
      message("Could not open #{path}: #{e.message}")
    end

    def toggle_visual
      index = current_index
      if @visual_active
        clear_visual
      else
        @visual_active = true
        @visual_anchor = index
        @tree.selection.mode = :multiple
      end
      rebuild_store
      select_index(index)
      update_status
    end

    def select_all_visual
      return if @visible_entries.empty?
      @visual_active = true
      @visual_anchor = 0
      @tree.selection.mode = :multiple
      select_index(@visible_entries.size - 1)
    end

    def clear_visual
      # Change the GTK mode while @visual_active is still true, so the
      # selection-changed callback does not call the single-selection API
      # during GTK's transition from multiple to single.
      @tree.selection.mode = :single if @tree && @visual_active
      @visual_active = false
      @visual_anchor = nil
    end

    # All labels have the same length, so none is a prefix of another.
    def easy_jump_labels(count)
      length = 1
      length += 1 while EJ_CHARS.size**length < count
      labels = EJ_CHARS
      (length - 1).times { labels = labels.product(EJ_CHARS).map(&:join) }
      labels.first(count)
    end

    # Row indexes currently scrolled into view. Falls back to all rows when
    # the tree is not realized (e.g. not yet shown).
    def easy_jump_visible_range
      all = 0..(@visible_entries.size - 1)
      ok, first, last = @tree.visible_range
      return all unless ok && first && last
      a = first.to_s.to_i
      b = last.to_s.to_i
      return all if b < a
      a.clamp(0, all.last)..b.clamp(0, all.last)
    rescue StandardError
      all
    end

    def easy_jump_start
      return if @visible_entries.empty?
      range = easy_jump_visible_range
      labels = easy_jump_labels(range.size)
      @easy_jump_targets = {}
      @easy_jump_labels = {}
      range.each_with_index do |index, i|
        entry = @visible_entries[index]
        @easy_jump_targets[labels[i]] = index
        @easy_jump_labels[entry.path] = labels[i]
      end
      @easy_jump_input = ""
      vma.kbd.set_keyhandling_override(method(:easy_jump_key))
      update_easy_jump_column
      update_status
    end

    def easy_jump_key(key, event_type)
      return true if event_type != :key_press
      easy_jump_input(key)
    end

    # Set only the label column. Rebuilding the store would reset the scroll
    # position, moving the labelled rows out of view.
    def update_easy_jump_column
      @store.each do |_model, path, iter|
        entry = @visible_entries[path.to_s.to_i]
        iter[COL_EJ] = easy_jump_markup(entry && @easy_jump_labels&.[](entry.path))
      end
    end

    def easy_jump_input(key)
      if key == "esc" || key.size != 1
        easy_jump_cancel
        return true
      end
      @easy_jump_input << key.upcase
      if (index = @easy_jump_targets[@easy_jump_input])
        easy_jump_cancel
        select_index(index)
      elsif @easy_jump_targets.keys.none? { |label| label.start_with?(@easy_jump_input) }
        easy_jump_cancel
      else
        update_status
      end
      true
    end

    def easy_jump_cancel(rebuild: true)
      return unless @easy_jump_targets
      vma.kbd.remove_keyhandling_override
      @easy_jump_targets = nil
      @easy_jump_labels = nil
      @easy_jump_input = ""
      update_easy_jump_column if rebuild && @store
      update_status if rebuild && @status
    end

    def visual_index?(index)
      return false unless @visual_active && @visual_anchor
      a, b = [@visual_anchor, current_index].minmax
      index.between?(a, b)
    end

    def toggle_mark
      entry = current_entry
      return unless entry
      @marked.include?(entry.path) ? @marked.delete(entry.path) : @marked.add(entry.path)
      idx = current_index
      rebuild_store
      select_index(idx + 1)
    end

    def toggle_preview(show)
      @preview_pane.visible = show
      update_preview if show
      @tree.grab_focus
    end

    PREVIEW_IMAGE_EXT = /\.(png|jpe?g|gif|bmp|webp|svg|tiff?|ico|xpm|tga)\z/i

    def update_preview
      entry = current_entry
      image = entry && preview_image?(entry) && preview_texture(entry.path)
      if image
        @preview.buffer.text = "#{entry.path}\n#{human_size(entry.size)}  #{image.width} x #{image.height} px"
        @preview_picture.paintable = image
      else
        @preview.buffer.text = entry ? preview_text(entry) : ""
        @preview_picture.paintable = nil
      end
      @preview_picture.visible = !!image
      # The text is only a two-line caption above an image.
      @preview_scroll.vexpand = !image
    end

    def preview_image?(entry)
      entry.kind != :directory && entry.name.match?(PREVIEW_IMAGE_EXT) &&
        File.file?(entry.path) && File.readable?(entry.path)
    end

    # nil when the file can't be decoded (it is then previewed as a file).
    def preview_texture(path)
      Gdk::Texture.new(GdkPixbuf::Pixbuf.new(file: path))
    rescue StandardError
      nil
    end

    def preview_text(entry)
      stat = File.lstat(entry.path)
      info = "#{entry.path}\n#{entry.kind}  #{human_size(stat.size)}  #{stat.mtime}\n\n"
      return info + directory_preview(entry.path) if entry.kind == :directory
      return info + "[not a regular readable file]" unless File.file?(entry.path) && File.readable?(entry.path)
      # read returns nil for an empty file, and nil.to_s is frozen.
      data = +(File.open(entry.path, "rb") { |f| f.read(PREVIEW_MAX_BYTES) }.to_s)
      data.force_encoding("UTF-8")
      data = data.scrub("") if File.size(entry.path) > PREVIEW_MAX_BYTES && !data.valid_encoding?
      return info + "[binary file]" if !data.valid_encoding? || data.include?("\0")
      lines = data.lines
      truncated = File.size(entry.path) > PREVIEW_MAX_BYTES || lines.size > PREVIEW_MAX_LINES
      info + lines.first(PREVIEW_MAX_LINES).join + (truncated ? "\n[...]" : "")
    rescue SystemCallError, IOError => e
      "[#{e.message}]"
    end

    def directory_preview(path)
      names = Dir.children(path)
      names = names.reject { |x| x.start_with?(".") } unless @show_hidden
      names = names.sort
      more = names.size > PREVIEW_MAX_LINES ? "\n[... #{names.size - PREVIEW_MAX_LINES} more]" : ""
      names.first(PREVIEW_MAX_LINES).join("\n") + more
    rescue SystemCallError => e
      "[#{e.message}]"
    end

    def show_help
      text = <<~HELP
        Graphical File Manager prototype

        j / k, arrows   move
        h / left        parent directory
        l / right       enter directory or open file
        enter           enter/open
        gg / G          first/last
        s               easy jump to a visible entry
        v               start/end visual range
        V               select all visible entries
        m               mark/unmark and move down
        a               actions for marks/selection/current entry
                        (each action has a key, e.g. d delete, q cancel)
        r               rename current entry
        yy              copy: path to clipboard, file to paste with p
                        (y alone with a visual range or marks)
        p               paste the copied (or cut) files here
                        (a copy with _copy1 etc. if the name is taken)
        .               show/hide hidden files
        R               reload directory
        o f             sort by filename
        o m             sort by modification time
        o s             sort by size (largest first)
        o g             sort by Git status (untracked first)
        o p             preview on/off
        /               search names, n / N next / previous match
        f               focus filter
        ?               this help
        tab             back to the buffer (tab there returns here)
        escape          close

        Action targets: marks first, then visual range, then current entry.
        Paste goes into the shown directory.
      HELP
      show_text_window("Graphical File Manager help", text)
    end

    def show_actions
      targets = target_entries
      win = make_modal_window("File actions")
      box = Gtk::Box.new(:vertical, 6)
      box.margin = 12
      actions_header_lines(targets).each do |line|
        label = Gtk::Label.new(line)
        label.xalign = 0
        box.append(label)
      end
      # label => [key, callback]; the key runs the action without the mouse.
      actions = {
        "Open" => ["o", proc { open_entries(targets) }],
        "Rename" => ["r", proc { rename_current }],
        "Delete" => ["d", proc { confirm_delete(targets) }],
        "Cut" => ["x", proc { set_file_clipboard(cut: targets.map(&:path)); message("#{targets.size} file(s) cut") }],
        "Copy" => ["y", proc { yank_paths(targets) }],
        "Paste here" => ["p", proc { paste_here }],
        "Zip…" => ["z", proc { prompt_zip(targets) }],
        "Backup…" => ["b", proc { prompt_backup(targets) }],
        "Properties" => ["i", proc { show_properties(targets) }],
      }
      actions.delete("Rename") if targets.size != 1
      # An empty directory (or nothing selected) can still be pasted into.
      actions.select! { |label, _| label == "Paste here" } if targets.empty?
      actions.delete("Paste here") if @cut_paths.empty? && @copied_paths.empty?
      return message("Graphical file manager: no files selected") if actions.empty?
      run_action = proc do |label|
        win.destroy
        run_dialog_callback("gfile #{label}") { actions[label][1].call }
      end
      actions.each do |label, (key, _)|
        box.append(action_button(key, label) { run_action.call(label) })
      end
      box.append(action_button("q", "Cancel") { win.destroy })
      win.set_child(box)
      by_key = actions.to_h { |label, (key, _)| [key, label] }
      @actions_key = proc do |char|
        if char == "q"
          win.destroy
          true
        elsif (label = by_key[char])
          run_action.call(label)
          true
        end
      end
      on_submit_escape(win, escape: proc { win.destroy }) do |keyval|
        @actions_key.call((Gdk::Keyval.to_unicode(keyval).chr(Encoding::UTF_8) rescue nil))
      end
      win.show
    end

    # "Target: ..." says what the actions apply to (marks, visual range or
    # the current entry); "Clipboard: ..." is what Paste here would paste.
    def actions_header_lines(targets)
      target = if targets.empty?
                 "nothing"
               elsif @marked.any?
                 "#{targets.size} marked"
               elsif @visual_active && @visual_anchor
                 "#{targets.size} in visual range"
               else
                 targets.first.name
               end
      lines = ["Target: #{target}"]
      cut = @cut_paths.any?
      paths = cut ? @cut_paths : @copied_paths
      if paths.any?
        what = paths.size == 1 ? File.basename(paths.first) : "#{paths.size} files"
        lines << "Clipboard: #{what} (#{cut ? "cut" : "copied"})"
      end
      lines
    end

    # A left-aligned button reading "<key>   <label>", the key in bold.
    def action_button(key, label, &callback)
      text = Gtk::Label.new
      text.set_markup("<b>#{CGI.escapeHTML(key)}</b>   #{CGI.escapeHTML(label)}")
      text.xalign = 0
      button = Gtk::Button.new
      button.set_child(text)
      button.signal_connect("clicked") { callback.call }
      button
    end

    def rename_current
      targets = target_entries
      return message("Graphical file manager: rename requires one selected item") unless targets.size == 1
      entry = targets.first
      OneInputAction.new(nil, "Rename <b>#{CGI.escapeHTML(entry.name)}</b>",
                         "New name", "Rename", proc { |name| rename_entry(entry, name) },
                         text: entry.name).run
    end

    def rename_entry(entry, name)
      name = name.to_s.strip
      return if name == entry.name
      if name.empty? || %w[. ..].include?(name) || name.include?(File::SEPARATOR)
        return message("Graphical file manager: invalid name")
      end
      destination = File.join(File.dirname(entry.path), name)
      return message("Graphical file manager: #{destination} already exists") if path_exists?(destination)
      File.rename(entry.path, destination)
      history_path_moved(entry.path, destination) # the edit history goes along
      refresh(select: destination)
    rescue SystemCallError => e
      message("Rename failed: #{e.message}")
    end

    def confirm_delete(targets)
      names = targets.map { |e| e.kind == :directory ? "#{e.name}/" : e.name }
      Gui.confirm("Delete #{targets.size} selected item(s)?",
                  proc { delete_entries(targets) }, list: names)
    end

    def delete_entries(targets)
      targets.each do |e|
        was_dir = File.directory?(e.path) && !File.symlink?(e.path)
        FileUtils.remove_entry_secure(e.path, false)
        history_path_deleted(e.path, was_dir) # so a new file of that name starts fresh
      end
    rescue SystemCallError => e
      message("Delete failed: #{e.message}")
    ensure
      # Also after a failure: some of the entries may be gone already.
      refresh
    end

    def paste_here
      cut = @cut_paths.any?
      sources = cut ? @cut_paths : @copied_paths
      return message("Graphical file manager: nothing to paste") if sources.empty?
      if (source = sources.find { |path| inside?(@directory, path) })
        return message("Graphical file manager: cannot paste #{File.basename(source)} into itself")
      end
      pasted = []
      sources.each do |path|
        next unless path_exists?(path)
        # Moving into the directory it already is in changes nothing.
        next if cut && File.dirname(path) == @directory
        destination = unique_destination(path)
        if cut
          FileUtils.mv(path, destination)
          history_path_moved(path, destination)
        else
          FileUtils.copy_entry(path, destination)
        end
        pasted << destination
      end
      set_file_clipboard if cut
      message("#{cut ? "Moved" : "Copied"} #{pasted.size} item(s) to #{@directory}")
      first_pasted = pasted.first
    rescue SystemCallError, ArgumentError => e
      message("Paste failed: #{e.message}")
    ensure
      refresh(select: first_pasted)
    end

    # yy: the full paths of the targets (one per line) to the system clipboard
    # and the registers, and the files to the manager's own clipboard for p.
    def yank_paths(targets = target_entries)
      paths = targets.map(&:path)
      return message("Graphical file manager: nothing to copy") if paths.empty?
      set_file_clipboard(copied: paths)
      vma.clipboard.set(paths.join("\n"))
      what = paths.size == 1 ? paths.first : "#{paths.size} paths"
      message("Copied #{what} (p pastes the file#{paths.size == 1 ? "" : "s"})")
      if @visual_active || @marked.any?
        index = current_index
        @marked.clear
        clear_visual
        rebuild_store
        select_index(index)
      end
      update_status
    end

    def set_file_clipboard(cut: [], copied: [])
      @cut_paths = cut
      @copied_paths = copied
      GraphicalFileManager.file_clipboard = [cut, copied]
    end

    # True when path is directory or somewhere under it.
    def inside?(path, directory)
      path = File.expand_path(path)
      directory = File.expand_path(directory)
      path == directory || path.start_with?(directory.end_with?("/") ? directory : "#{directory}/")
    end

    def path_exists?(path)
      File.exist?(path) || File.symlink?(path)
    end

    def unique_destination(source, directory = @directory)
      destination = File.join(directory, File.basename(source))
      return destination unless path_exists?(destination)
      base = File.basename(source, ".*")
      ext = File.extname(source)
      i = 1
      loop do
        candidate = File.join(directory, "#{base}_copy#{i}#{ext}")
        return candidate unless path_exists?(candidate)
        i += 1
      end
    end

    def prompt_zip(targets)
      default = targets.size == 1 ? "#{targets.first.name}.zip" : "#{File.basename(@directory)}.zip"
      OneInputAction.new(nil, "Create zip archive", "Archive path", "Create",
                         proc { |path| create_zip(targets, path) }, text: default).run
    end

    def create_zip(targets, path)
      return message("Graphical file manager: archive path is empty") if path.to_s.strip.empty?
      destination = File.expand_path(path.to_s.strip, @directory)
      # zip appends .zip to a name without an extension.
      destination += ".zip" if File.extname(destination).empty?
      # "./" keeps names starting with "-" from being read as options.
      args = targets.map { |e| "./#{File.basename(e.path)}" }
      _out, err, status = Open3.capture3("zip", "-r", "-y", destination, *args, chdir: @directory)
      message(status.success? ? "Created #{destination}" : "Zip failed: #{err.strip}")
      refresh(select: destination) if status.success?
    rescue SystemCallError => e
      message("Zip failed: #{e.message}")
    end

    def prompt_backup(targets)
      OneInputAction.new(nil, "Back up selected items", "Destination directory", "Back up",
                         proc { |path| backup_entries(targets, path) }).run
    end

    def backup_entries(targets, path)
      return message("Graphical file manager: destination is empty") if path.to_s.strip.empty?
      destination = File.expand_path(path.to_s.strip, @directory)
      return message("Graphical file manager: destination is not a directory") unless File.directory?(destination)
      if (target = targets.find { |e| e.kind == :directory && inside?(destination, e.path) })
        return message("Graphical file manager: cannot back up #{target.name} into itself")
      end
      # Never overwrite an earlier backup.
      targets.each { |e| FileUtils.copy_entry(e.path, unique_destination(e.path, destination)) }
      message("Backed up #{targets.size} item(s) to #{destination}")
      refresh if destination == @directory
    rescue SystemCallError => e
      message("Backup failed: #{e.message}")
    end

    def show_properties(targets)
      text = targets.map do |e|
        stat = File.lstat(e.path)
        "#{e.path}\n  #{e.kind}, #{human_size(stat.size)}, modified #{stat.mtime}"
      rescue SystemCallError => ex
        "#{e.path}\n  [#{ex.message}]"
      end.join("\n\n")
      show_text_window("Properties", text)
    end

    def show_text_window(title, text)
      win = make_modal_window(title)
      win.set_default_size(600, 500)
      view = Gtk::TextView.new
      view.editable = false
      view.cursor_visible = false
      view.monospace = true
      view.buffer.text = text
      scroll = Gtk::ScrolledWindow.new
      scroll.set_child(view)
      win.set_child(scroll)
      on_submit_escape(win, escape: proc { win.destroy })
      win.show
    end

    # Reload, keeping the cursor on the same entry when it still exists.
    def refresh(select: nil)
      load_directory(@directory, select: select || current_entry&.path)
    end

    def set_sort(order)
      @sort = order
      apply_filter
    end

    def update_status
      marked = @marked.size
      selected = target_entries.size
      mode = @visual_active ? "VISUAL   " : ""
      jump = @easy_jump_targets ? "JUMP #{@easy_jump_input}   " : ""
      @status.text = "#{mode}#{jump}#{@visible_entries.size} entries   #{selected} selected   #{marked} marked   sort: #{@sort}"
    end

    def human_size(bytes)
      return "#{bytes} B" if bytes < 1024
      units = %w[KB MB GB TB]
      value = bytes.to_f
      unit = "B"
      while value >= 1024 && units.any?
        value /= 1024
        unit = units.shift
      end
      format(value < 10 ? "%.1f %s" : "%.0f %s", value, unit)
    end
  end

  # [action id, keys (each in mode gfile), Browser method and arguments, description]
  KEY_ACTIONS = [
    ["gfile.down", ["j", "down"], [:move, 1], "Next entry"],
    ["gfile.up", ["k", "up"], [:move, -1], "Previous entry"],
    ["gfile.first", ["g g"], [:select_index, 0], "First entry"],
    ["gfile.last", ["G"], [:select_last], "Last entry"],
    ["gfile.parent", ["h", "left"], [:parent_directory], "Parent directory"],
    ["gfile.activate", ["l", "right", "enter"], [:activate_current], "Enter the directory or open the file(s)"],
    ["gfile.easy_jump", ["s"], [:easy_jump_start], "Easy jump to a visible entry"],
    ["gfile.visual", ["v"], [:toggle_visual], "Start/end visual range"],
    ["gfile.select_all", ["V"], [:select_all_visual], "Select all visible entries"],
    ["gfile.mark", ["m"], [:toggle_mark], "Mark/unmark and move down"],
    ["gfile.actions", ["a"], [:show_actions], "Actions for the marked/selected/current entries"],
    ["gfile.rename", ["r"], [:rename_current], "Rename the current entry"],
    ["gfile.yank", ["y y"], [:yank_paths], "Copy: paths to the clipboard, files to paste with p"],
    ["gfile.paste", ["p"], [:paste_here], "Paste the copied (or cut) files here"],
    ["gfile.toggle_hidden", ["."], [:flip_hidden], "Show/hide hidden files"],
    ["gfile.refresh", ["R"], [:refresh], "Reload the directory"],
    ["gfile.sort_name", ["o f"], [:set_sort, :name], "Sort by file name"],
    ["gfile.sort_mtime", ["o m"], [:set_sort, :mtime], "Sort by modification time"],
    ["gfile.sort_size", ["o s"], [:set_sort, :size], "Sort by size (largest first)"],
    ["gfile.sort_git", ["o g"], [:set_sort, :git], "Sort by Git status (untracked first)"],
    ["gfile.toggle_preview", ["o p"], [:flip_preview], "Preview on/off"],
    ["gfile.search", ["/"], [:start_search], "Search entry names"],
    ["gfile.search_next", ["n"], [:search_jump, 1], "Next search match"],
    ["gfile.search_prev", ["N"], [:search_jump, -1], "Previous search match"],
    ["gfile.filter", ["f"], [:start_filter], "Focus the filter"],
    ["gfile.help", ["?"], [:show_help], "Help"],
    ["gfile.escape", ["esc"], [:escape], "Leave visual mode, or close"],
    ["gfile.put_aside", ["tab"], [:put_aside], "Back to the buffer; tab there returns here"],
  ].freeze

  class << self
    attr_reader :browser
    attr_accessor :key_target
    attr_writer :file_clipboard

    # [cut paths, copied paths], kept between browsers
    def file_clipboard
      @file_clipboard ||= [[], []]
    end

    def open
      if @browser && !@browser.shown?
        resume(@browser)
      elsif @browser
        @browser.close
        @browser = nil
      else
        browser = Browser.new
        @browser = browser if browser.run
      end
    end

    def close
      @browser&.close
      @browser = nil
    end

    # Open (or move the open one to) directory, e.g. enter on a path in a buffer.
    def open_directory(path)
      vma.gui.forget_suspended_tool
      close
      browser = Browser.new(path)
      @browser = browser if browser.run
    end

    # Show a put-aside browser again, as it was left.
    def resume(browser)
      vma.gui.forget_suspended_tool
      @browser = browser
      @browser = nil unless browser.run
    end

    def browser_closed(browser)
      @browser = nil if @browser.equal?(browser)
    end
  end
end

def graphical_file_manager_init
  return if vma.actions.include?("gfile.open")
  reg_act("gfile.open", proc { GraphicalFileManager.open }, "Open graphical file manager")
  add_keys "graphical_file_manager", { "C , o" => "gfile.open" }
  # editor-wide: not saved in the buffer's mode stack
  vma.kbd.add_mode("gfile", :gfile, name: "File manager", scope: :editor)
  GraphicalFileManager::KEY_ACTIONS.each do |id, keys, (meth, *args), desc|
    reg_act(id, proc { GraphicalFileManager.key_target&.send(meth, *args) }, "File manager: #{desc}")
    bindkey keys.map { |k| "gfile #{k}" }.join(" || "), id, keywords: "graphical_file_manager"
  end
  vma.gui.menu.add_module_action("gfile.open", "Graphical File Manager")
end

def graphical_file_manager_disable
  vma.gui.forget_suspended_tool
  GraphicalFileManager.close
  unbindkey "C , o"
  unbindkey "gfile", include_child_nodes: true
  GraphicalFileManager::KEY_ACTIONS.each { |id, *| unreg_act(id) }
  unreg_act("gfile.open")
  vma.gui.menu.remove_module_action("gfile.open")
end
end
