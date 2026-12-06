require "fileutils"
require "open3"
require "set"

module Vimamsa

class FileManager
  @@cur = nil # Current object of class

  def initialize()
    @buf = nil
    @cut_files = []
    @copied_files = []
    @marked = [] # full paths marked for deletion ("fexp d"), deleted on enter
    @preview = false   # show the start of the file under the cursor in column 2
    @preview_buf = nil
    @preview_file = nil
  end

  def self.chdir_parent()
    with_cur { |fm| fm.chdir_parent }
  end

  def self.cur()
    return @@cur
  end

  # Run the block with the active FileManager. No-op (with a message) if the
  # file selector has never been opened, i.e. @@cur is still nil.
  def self.with_cur()
    if @@cur.nil?
      message("File selector is not open")
      return nil
    end
    return yield @@cur
  end

  def self.init()
    reg_act("file.explorer", proc { FileManager.new.run; vma.kbd.set_mode(:file_exp) }, "File selector")

    reg_act("fexp.chdir_parent", proc { FileManager.chdir_parent }, "File selector")
    reg_act("fexp.select", proc { buf.module.select_line }, "Open file / enter directory, or delete the marked files")
    reg_act("fexp.mark_delete", proc { FileManager.with_cur { |fm| fm.mark_delete } },
            "Mark the file (or the selected lines) for deletion; enter deletes")

    reg_act("fexp.sort_mtime", proc { FileManager.with_cur { |fm| fm.sort_mtime } }, "Sort based on time")
    reg_act("fexp.sort_fname", proc { FileManager.with_cur { |fm| fm.sort_fname } }, "Sort based on file name")

    bindkey "C , j f", "file.explorer"
    bindkey "C , f", "file.explorer"

    # bindkey "C o", :delete_state

    vma.kbd.add_minor_mode("fexp", :file_exp, :command)

    reg_act("fexp.toggle_preview", proc { FileManager.with_cur { |fm| fm.toggle_preview } },
            "Preview the file under the cursor in the other column")
    bindkey "fexp o p", "fexp.toggle_preview"

    bindkey "fexp d", "fexp.mark_delete"
    # Visual mode is not a fexp mode: the condition keeps the binding to the
    # file selector's buffer (and wins over the plain "V d")
    bindkey "V d(vma.buf.module.class==Vimamsa::FileManager)", "fexp.mark_delete"

    bindkey "fexp o m", "fexp.sort_mtime"
    bindkey "fexp o f", "fexp.sort_fname"

    # These are not yet safe to use
    if cnf.fexp.experimental?
      reg_act("fexp.cut_file", proc { FileManager.with_cur { |fm| fm.cut_file } }, "Cut file (to paste elsewhere)")
      reg_act("fexp.copy_file", proc { FileManager.with_cur { |fm| fm.copy_file } }, "Copy file (to paste elsewhere)")
      reg_act("fexp.delete_file", proc { FileManager.with_cur { |fm| fm.delete_file } }, "Delete current file")
      reg_act("fexp.paste_files", proc { FileManager.with_cur { |fm| fm.paste_files } }, "Move previously cut files here")

      bindkey "fexp x", "fexp.cut_file" # "d" marks for deletion
      bindkey "fexp y y", "fexp.copy_file"
      bindkey "fexp p p", "fexp.paste_files"
    end

    # bindkey "fexp l", ["fexp.right", proc { debug "==fexp_right==" }, ""]
    bindkey "fexp h", "fexp.chdir_parent"
    bindkey "fexp esc", ["fexp.quit", proc { FileManager.with_cur { |fm| fm.quit } }, "Close the file manager"]
    bindkey "fexp enter", "fexp.select"
    bindkey "fexp l", "fexp.select"

    @sort_by = :name
  end

  def chdir_parent
    dir_to_buf(fullp(".."))
  end

  def run
    @@cur = self
    ld = buflist.get_last_dir
    dir_to_buf(ld)
    # debug "ld=#{ld}"
    # dlist = Dir["#{ld}/*"]
  end

  def sort_mtime
    @sort_by = :mtime
    dir_to_buf(@ld)
  end

  def sort_fname
    @sort_by = :name
    dir_to_buf(@ld)
  end

  def paste_files
    if !@cut_files.empty?
      message "MOVE FILES #{@cut_files.join(",")} TO #{@ld} "
      # Thread.new {
      for fn in @cut_files
        dest = File.directory?(@ld) ? File.join(@ld, File.basename(fn)) : @ld
        FileUtils.move(fn, @ld)
        history_path_moved(fn, dest) # the edit history goes along
        debug "FileUtils.move(#{fn}, #{@ld})"
      end
    elsif !@copied_files.empty?
      for fn in @copied_files
        bn = File.basename(fn)
        bnwe = File.basename(fn, ".*")
        ext = File.extname(fn)
        dst = "#{@ld}/#{bn}"
        break if !File.exist?(fn)
        if dst == fn #or File.exist?(dst)
          i = 1
          exists = true
          while File.exist?(dst)
            dst = "#{@ld}/#{bnwe}_copy#{i}#{ext}"
            i += 1
          end
        elsif File.exist?(dst)
          message("File #{dst} already exists")
          break
          #TODO: confirm if user wants to replace existing file
        end
        message "FileUtils.copy_entry(#{fn}, #{dst})"
        FileUtils.copy_entry(fn, dst, preserve = false, dereference_root = false, remove_destination = false)
      end
    else
      message "Nothing to paste, cut/copy some files first!"
      return
    end
    # }
    @cut_files = []
    @copied_files = []
    refresh
  end

  def cut_file
    fn = cur_file
    debug "CUT FILE #{fn}", 2
    @cut_files << fn if !@cut_files.include?(fn)
    @copied_files = []
  end

  def copy_file
    fn = cur_file
    debug "COPY FILE #{fn}", 2
    @copied_files << fn
    @cut_files = []
  end

  def delete_file_confirmed(*args)
    debug args, 2
    deleted = []
    for fn in @files_to_delete.to_a
      message "Deleting file #{fn}"
      begin
        was_dir = File.directory?(fn) && !File.symlink?(fn)
        FileUtils.remove_entry_secure(fn, force = false)
        history_path_deleted(fn, was_dir) # so a new file of that name starts fresh
        deleted << fn
      rescue StandardError => e
        message "Could not delete #{fn}: #{e.message}"
      end
    end
    @marked -= deleted
    @files_to_delete = nil
    remove_lines_of(deleted)
  end

  # Take the lines of the deleted files out of the list without rebuilding it:
  # the cursor stays on the same entry (or on the next one, if its own file was
  # deleted) and the view does not scroll.
  def remove_lines_of(fns)
    return if fns.empty?
    names = fns.select { |fn| File.dirname(fn) == @ld }.map { |fn| File.basename(fn) }
    lnums = []
    @buf.to_s.lines.each_with_index { |l, i|
      lnums << i if i >= @header.size && names.include?(l.chomp) && l.chomp != ".."
    }
    @cdirs.reject! { |d| names.include?(d[0]) }
    @cfiles.reject! { |f| names.include?(f[0]) }
    return show_marks if lnums.empty?

    lpos = @buf.lpos
    # Bottom up: the line numbers above stay valid
    lnums.reverse_each { |i|
      r = @buf.line_range(i, 1)
      @buf.delete_range(r.begin, r.end, register: false)
    }
    @buf.view.handle_deltas
    @buf.mark_unmodified
    lpos -= lnums.count { |i| i < lpos }
    lpos = lpos.clamp(0, [@buf.line_ends.size - 1, 0].max)
    @buf.set_line_and_column_pos(lpos, 0)
    @preview_file = :none # the file under the cursor changed
    update_preview if @preview
    show_marks
  end

  # The file under the cursor, or in visual mode every file on the selected lines
  def delete_file
    fns = @buf.visual_mode? ? selected_files : [cur_file].compact
    @buf.end_visual_mode if @buf.visual_mode?
    fns = fns.select { |fn| File.file?(fn) || File.directory?(fn) }
    if fns.empty?
      message "Nothing to delete"
      return
    end
    @files_to_delete = fns #TODO: set as parameter to confirm_box
    if fns.size == 1
      what = File.directory?(fns[0]) ? "directory" : "file"
      Gui.confirm("Delete the #{what}?", self.method("delete_file_confirmed"), list: [fns[0]])
    else
      names = fns.map { |fn| File.basename(fn) + (File.directory?(fn) ? "/" : "") }
      Gui.confirm("Delete #{fns.size} files/directories in #{GLib::Markup.escape_text(@ld)}?",
                  self.method("delete_file_confirmed"), list: names)
    end
  end

  # --- Marking for deletion --------------------------------------------------
  # "d" toggles the mark of the file under the cursor (or of every file on the
  # selected lines in visual mode) and moves to the line below. Enter (select_line)
  # then asks to delete the marked files.

  attr_reader :marked

  def mark_delete
    if @buf.visual_mode?
      fns = selected_files
      @buf.end_visual_mode
      # All selected become marked, unless all of them already were
      if fns.all? { |fn| @marked.include?(fn) }
        @marked -= fns
      else
        @marked |= fns
      end
    else
      fn = cur_file
      if fn && !@buf.get_current_line.strip.empty? && File.basename(fn) != ".."
        @marked.include?(fn) ? @marked.delete(fn) : (@marked << fn)
      end
      if @buf.lpos + 1 < @buf.line_ends.size
        @buf.set_line_and_column_pos(@buf.lpos + 1, 0)
      end
    end
    show_marks
    message(@marked.empty? ? "No files marked" : "#{@marked.size} marked for deletion, enter to delete")
  end

  def apply_deletions
    @marked.select! { |fn| File.exist?(fn) || File.symlink?(fn) }
    if @marked.empty?
      show_marks
      return
    end
    @files_to_delete = @marked.dup
    names = @files_to_delete.map { |fn|
      n = File.dirname(fn) == @ld ? File.basename(fn) : fn
      File.directory?(fn) ? "#{n}/" : n
    }
    Gui.confirm("Delete #{names.size} marked file#{names.size > 1 ? "s" : ""}?",
                self.method("delete_file_confirmed"), list: names)
  end

  # Marked lines in the current directory are shown in red, struck through
  def show_marks
    view = vma.gui.buffers[@buf.id]
    return if view.nil?
    vbuf = view.buffer
    tag = vbuf.tag_table.lookup("fexp_marked")
    if tag.nil?
      tag = vbuf.create_tag("fexp_marked")
      tag.foreground = theme_color(:fexp_marked_fg)
      tag.strikethrough = true
    end
    vbuf.remove_tag(tag, vbuf.start_iter, vbuf.end_iter)
    @buf.to_s.lines.each_with_index { |l, i|
      next if i < @header.size
      next if !@marked.include?(fullp(l.chomp))
      r = @buf.line_range(i, 1)
      vbuf.apply_tag(tag, vbuf.get_iter_at(:offset => r.begin), vbuf.get_iter_at(:offset => r.last))
    }
  end

  # Files and directories on the lines of the visual selection (not "..")
  def selected_files
    r = @buf.get_visual_mode_range
    l1 = @buf.get_line_pos(r.begin)
    l2 = @buf.get_line_pos(r.end)
    fns = []
    for lnum in l1..l2
      next if lnum < @header.size
      name = @buf[@buf.line_range(lnum, 1)].chomp
      next if name.strip.empty? || name == ".."
      fns << fullp(name)
    end
    fns
  end

  # Main inteface, show contents of current dir
  def dir_to_buf(dirpath, b = nil)
    # File.stat("testfile").mtime

    debug "last file: #{vma.buffers.last_file}", 2
    lastf = vma.buffers.last_file
    jumpto = nil
    if !lastf.nil? and File.dirname(lastf) == dirpath
      jumpto = File.basename(lastf)
    end
    vma.buffers.last_dir = dirpath
    dirpath = File.expand_path(dirpath)
    @header = []
    @git_tracked = git_tracked_names(dirpath)
    @header << (@git_tracked ? "#{dirpath}  (git: untracked in italics)" : "#{dirpath}")
    @header << "=" * 40
    @ld = dirpath # Path to current directory
    @dlist = Dir.children(@ld).sort
    @cdirs = [] # Dirs in current directory [name, stat]
    @cfiles = [] # Files in current directory
    for x in @dlist
      fpath = fullp(x)

      ok = true
      begin
        fstat = File.stat(fpath)
      rescue Errno::ENOENT # Broken link or something
        next
      end
      next if x[0] == "."
      if File.directory?(fpath)
        @cdirs << [x, fstat]
      else
        @cfiles << [x, fstat]
      end
    end

    @cdirs.sort_by! { |x| x[1].mtime }.reverse! if @sort_by == :mtime
    @cdirs.sort_by! { |x| x[0] } if @sort_by == :name
    @cfiles.sort_by! { |x| x[1].mtime }.reverse! if @sort_by == :mtime
    @cfiles.sort_by! { |x| x[1].size }.reverse! if @sort_by == :size
    @cfiles.sort_by! { |x| x[0] } if @sort_by == :name

    s = ""
    s << @header.join("\n")
    s << "\n"
    s << "..\n"
    @cdirs.each do |d|
      s << "#{d[0]}\n"
    end
    s << "\n"
    jumppos = nil
    for f in @cfiles
      if f[0] == jumpto
        jumppos = s.size
      end
      s << "#{f[0]}\n"
      # s << @cfiles.join("\n")
    end

    if @buf.nil?
      @buf = create_new_buffer(s, "filemgr")
      @buf.default_mode = :file_exp
      @buf.module = self
      @buf.active_kbd_mode = :file_exp
    else
      @buf.set_content(s)
    end
    if jumppos
      @buf.set_pos(jumppos)
    else
      @buf.set_line_and_column_pos(@header.size, 0)
    end

    if @cdirs.size > 0
      r = vma.buf.line_range(2, @cdirs.size+1)
      
      # Hilight works only if done after buffer is drawn
      run_as_idle proc { Gui.hilight_range(vma.buf, r, color: theme_color(:search_jump)) }
    end
    show_marks if !@marked.empty?
    show_git_status
  end

  def fullp(fn)
    "#{@ld}/#{fn}"
  end

  def refresh
    # TODO: only apply diff
    lpos = @buf.lpos
    # cpos = @buf.cpos
    dir_to_buf(@ld)
    # The list can be shorter now (files deleted)
    lpos = lpos.clamp(0, [@buf.line_ends.size - 1, 0].max)
    @buf.set_line_and_column_pos(lpos, 0)
  end

  def cur_file
    return nil if @buf.lpos < @header.size
    fn = fullp(@buf.get_current_line[0..-2])
    return fn
  end

  def select_line
    # return if @buf.lpos < @header.size
    # debug "def select_line"
    # fn = fullp(@buf.get_current_line[0..-2])
    if !@marked.empty?
      apply_deletions
      return
    end
    fn = cur_file
    return if fn.nil?
    if File.directory?(fn)
      debug "CHDIR: #{fn}"
      dir_to_buf(fn)
      # elsif vma.can_open_extension?(fn)
      # jump_to_file(fn)
    elsif file_is_text_file(fn)
      close_preview
      if vma.gui.two_column
        # The file opens in the other column; the file list stays in its own
        other = vma.gui.active_window[:id] == 1 ? 2 : 1
        vma.gui.set_active_window(other)
        jump_to_file(fn)
      else
        jump_to_file(fn)
        vma.buffers.close_other_buffer(@buf.id)
      end
    else
      open_with_default_program(fn)
    end
  end

  def quit
    close_preview
    @buf.close
  end

  # --- Preview ---------------------------------------------------------------
  # With preview on, the other column shows the beginning of the file (or the
  # entries of the directory) under the cursor. The file is not opened: the
  # text goes to a scratch buffer that is closed with the preview.

  PREVIEW_MAX_LINES = 200
  PREVIEW_MAX_BYTES = 64 * 1024

  attr_reader :preview_buf

  def preview?
    @preview
  end

  def toggle_preview
    if @preview
      close_preview
      message("File preview off")
    else
      vma.gui.set_two_column if !vma.gui.two_column
      @preview = true
      message("File preview on")
      update_preview
    end
  end

  # Called by Buffer#set_pos whenever the cursor of the file list moves
  def cursor_moved
    update_preview if @preview
  end

  def update_preview
    return if !@preview || @buf.nil?
    if !vma.gui.two_column # the other column was closed meanwhile
      close_preview
      return
    end
    fn = cur_file
    fn = nil if fn && @buf.get_current_line.strip.empty?
    return if fn == @preview_file && !@preview_buf.nil?
    @preview_file = fn

    if @preview_buf.nil? || bufs.get_buffer_by_id(@preview_buf.id).nil?
      @preview_buf = create_new_buffer("\n", "preview", false)
    end
    if preview_image?(fn)
      show_preview_image(fn)
    else
      info = preview_info(fn)
      @preview_buf.set_content(info ? "#{info}\n#{preview_text(fn)}" : preview_text(fn))
      set_preview_language(fn)
    end
    style_preview_info if fn
    w2 = vma.gui.windows[2]
    if w2 && w2[:sw].child != vma.gui.buffers[@preview_buf.id]
      vma.gui.set_buffer_to_window(@preview_buf.id, 2)
    end
  end

  # First row of the preview: modification time and size (entries for a directory)
  def preview_info(fn)
    return nil if fn.nil?
    st = File.stat(fn)
    date = st.mtime.strftime("%Y-%m-%d %H:%M")
    if st.directory?
      n = Dir.children(fn).count { |x| x[0] != "." } rescue nil
      return n ? "#{date}  #{n} #{n == 1 ? "entry" : "entries"}" : date
    end
    "#{date}  #{human_size(st.size)}#{git_info(fn)}"
  rescue SystemCallError
    nil
  end

  # --- Git -------------------------------------------------------------------

  # nil when the directory is not in a git work tree (or git is not
  # installed), else the names in it that git tracks: files, and directories
  # with a tracked file somewhere below
  attr_reader :git_tracked

  def git_tracked_names(dir)
    out, _err, st = Open3.capture3("git", "-C", dir, "ls-files", "-z", "--", ".")
    return nil if !st.success?
    out.force_encoding("UTF-8").split("\0").map { |x| x.split("/", 2)[0] }.to_set
  rescue SystemCallError # no git
    nil
  end

  def git_tracked?(name)
    @git_tracked.nil? || @git_tracked.include?(name)
  end

  def git_info(fn)
    return "" if @git_tracked.nil? || File.dirname(fn) != @ld
    git_tracked?(File.basename(fn)) ? "  git: tracked" : "  git: untracked"
  end

  # Untracked entries in dim italics. Directories keep their own color (that
  # tag is created later and wins), so italics is the common sign.
  def show_git_status
    return if @git_tracked.nil?
    view = vma.gui.buffers[@buf.id]
    return if view.nil?
    vbuf = view.buffer
    tag = vbuf.tag_table.lookup("fexp_untracked")
    if tag.nil?
      tag = vbuf.create_tag("fexp_untracked")
      tag.foreground = theme_color(:fexp_untracked_fg)
      tag.style = :italic
    end
    vbuf.remove_tag(tag, vbuf.start_iter, vbuf.end_iter)
    @buf.to_s.lines.each_with_index { |l, i|
      next if i < @header.size
      name = l.chomp
      next if name.empty? || name == ".." || git_tracked?(name)
      r = @buf.line_range(i, 1)
      vbuf.apply_tag(tag, vbuf.get_iter_at(:offset => r.begin), vbuf.get_iter_at(:offset => r.last))
    }
  end

  def human_size(n)
    return "#{n} bytes" if n < 1024
    units = %w[KB MB GB TB]
    x = n.to_f
    u = -1
    while x >= 1024 && u < units.size - 1
      x /= 1024
      u += 1
    end
    "#{x < 10 ? format("%.1f", x) : x.round} #{units[u]} (#{n} bytes)"
  end

  # The info row in a dim color, apart from the file's text below it
  def style_preview_info
    view = vma.gui.buffers[@preview_buf.id]
    return if view.nil?
    vbuf = view.buffer
    tag = vbuf.tag_table.lookup("fexp_preview_info")
    if tag.nil?
      tag = vbuf.create_tag("fexp_preview_info")
      tag.foreground = theme_color(:gutter_fg)
      tag.style = :italic
    end
    lend = vbuf.start_iter
    lend.forward_to_line_end
    vbuf.apply_tag(tag, vbuf.start_iter, lend)
  end

  def preview_text(fn)
    return "" if fn.nil?
    if File.directory?(fn)
      begin
        ents = Dir.children(fn).reject { |x| x[0] == "." }.sort
      rescue SystemCallError => e
        return "[#{e.message}]"
      end
      ents = ents.map { |x| File.directory?(File.join(fn, x)) ? "#{x}/" : x }
      more = ents.size > PREVIEW_MAX_LINES ? "\n[... #{ents.size - PREVIEW_MAX_LINES} more]" : ""
      return ents[0, PREVIEW_MAX_LINES].join("\n") + more
    end
    return "[not a regular file]" if !File.file?(fn)
    return "[not readable]" if !File.readable?(fn)
    size = File.size(fn)
    return "[empty file]" if size == 0
    str = File.open(fn, "rb") { |f| f.read(PREVIEW_MAX_BYTES) }.to_s
    str.force_encoding("UTF-8")
    # A cut in the middle of a multi-byte char is not a sign of a binary file
    str = str.scrub("") if size > PREVIEW_MAX_BYTES && !str.valid_encoding?
    if !str.valid_encoding? || str.include?("\0")
      return "[binary file, #{size} bytes]"
    end
    lines = str.lines
    truncated = size > PREVIEW_MAX_BYTES || lines.size > PREVIEW_MAX_LINES
    str = lines[0, PREVIEW_MAX_LINES].join
    str << "\n" if str[-1] != "\n"
    str << "[...]" if truncated
    str
  rescue SystemCallError, IOError => e
    "[#{e.message}]"
  end

  PREVIEW_IMAGE_EXT = /\.(png|jpe?g|gif|bmp|webp|svg|tiff?|ico|xpm|tga)\z/i

  def preview_image?(fn)
    !fn.nil? && fn.match?(PREVIEW_IMAGE_EXT) && File.file?(fn) && File.readable?(fn)
  end

  # The image, scaled to the width of the column, with its size below it.
  # Not Buffer#add_image: that makes the buffer current.
  def show_preview_image(fn)
    view = vma.gui.buffers[@preview_buf.id]
    begin
      img = ResizableImage.new(fn, view)
    rescue StandardError => e # not loadable by GdkPixbuf
      @preview_buf.set_content("[image: #{e.message}]")
      set_preview_language(nil)
      return
    end
    info = "#{preview_info(fn)}  #{img.pixbuf.width} x #{img.pixbuf.height} px"
    @preview_buf.set_content("#{info}\n \n")
    set_preview_language(nil)
    vbuf = view.buffer
    at = info.size + 1 # the " " on the second row
    vbuf.delete(vbuf.get_iter_at(:offset => at), vbuf.get_iter_at(:offset => at + 1))
    anchor = vbuf.create_child_anchor(vbuf.get_iter_at(:offset => at))
    view.add_child_at_anchor(img, anchor)
    img.set_draw_func { |widget, cr| img.do_draw(widget, cr) }
    img.scale_image
    @preview_buf.images << { :path => fn, :obj => img, :anchor => anchor }
    # The column has its real width only after it is drawn
    run_as_idle proc { img.scale_image if !img.destroyed?; false }
  end

  # Syntax highlighting by the file name, as when the file is opened
  def set_preview_language(fn)
    view = vma.gui.buffers[@preview_buf.id]
    return if view.nil?
    lang = nil
    if fn && File.file?(fn)
      lm = GtkSource::LanguageManager.new
      lm.set_search_path(lm.search_path << ppath("lang/"))
      lang = lm.guess_language(fn)
    end
    view.buffer.language = lang
    view.buffer.highlight_syntax = !lang.nil?
  end

  # Turn preview off and give the other column back its previous buffer
  def close_preview
    @preview = false
    @preview_file = nil
    pb = @preview_buf
    @preview_buf = nil
    return if pb.nil? || bufs.get_buffer_by_id(pb.id).nil?
    shown = vma.gui.two_column && vma.gui.windows[2] &&
            vma.gui.windows[2][:sw].child == vma.gui.buffers[pb.id]
    bufs.close_other_buffer(pb.id)
    if shown
      last = bufs.get_last_visited_id
      if last && last != @buf&.id
        vma.gui.set_buffer_to_window(last, 2)
      else
        bf = create_new_buffer("\n\n", "buff", false)
        vma.gui.set_buffer_to_window(bf.id, 2)
      end
    end
  end
end
end # module Vimamsa
