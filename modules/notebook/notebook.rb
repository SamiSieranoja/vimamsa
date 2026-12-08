# Calculation notebook: Jupyter-style cells in an ordinary buffer, evaluated
# with rocktave (an Octave-like calculator whose input is Ruby,
# https://github.com/SamiSieranoja/rocktave).
#
# A cell is a block of lines between blank lines. Running it writes the
# results under the code as "#> " lines, which replace the results of the
# previous run. They are Ruby comments, so the cell can be run again as it is:
#
#   A = [4 1; 2 3]
#   x = Linalg.solve(A, [1 2])
#   #> 0.1000  0.6000
#
#   x.sum
#   #> 0.7000
#
# Every buffer has its own session, so variables carry over from one cell to
# the next, as in Jupyter. Each line (or multi-line input, such as a matrix
# or a def) shows its value unless it ends with ";", as in Octave. Lines that
# start with "#" are comments, for text between the calculations.
#
#   , x x  run the cell at the cursor and go to the next one
#   , x a  run all cells, top to bottom, in a new session
#   , x c  remove all results
#   , x r  new session for this buffer (forget the variables)
#
# rocktave is found with `require "rcalc"` (an installed gem, or the load
# path), or in cnf.notebook.rocktave_dir (custom.rb):
#   cnf.notebook.rocktave_dir = "~/src/rocktave"
# It needs Ruby 3.4 (for Prism) and the numo-narray gem. ~/.rcalcrc is
# evaluated in every new session, as by the rcalc.rb command.

module Vimamsa
module Notebook
  OUT_RE = /\A#>( |$)/

  # Line indexes (0-based) of one cell: its first line, its last line of
  # code, and its last line (the last result line, or last_code)
  Cell = Struct.new(:first, :last_code, :last)

  # Builds the engine of a new session: an object with #chunks(lines) and
  # #run(src) { |result| result.text } (Rcalc::Session). Tests set their own.
  class << self
    attr_writer :engine_factory
  end

  def self.engine_factory
    @engine_factory ||= proc { load_rocktave; Rcalc::Session.new }
  end

  def self.load_rocktave
    return if defined?(Rcalc::Session)
    begin
      require "rcalc"
    rescue LoadError
      dir = cnf.notebook.rocktave_dir!
      raise LoadError, "rocktave not found: set cnf.notebook.rocktave_dir in custom.rb" if dir.nil?
      require File.join(File.expand_path(dir), "lib", "rcalc")
    end
  rescue LoadError => e
    # A gem rocktave needs: for the Ruby the editor runs on (the AppImage has
    # its own Ruby, which looks for gems only in its own dir and ~/.gem)
    gem = e.message[/-- (numo\/narray|prism)/, 1]
    raise if gem.nil?
    raise LoadError, "rocktave needs the #{gem.sub("/", "-")} gem for #{RbConfig.ruby}: " \
                     "#{RbConfig.ruby} -S gem install --user-install #{gem.sub("/", "-")}"
  end

  # The buffer's session, created on first use. Kept in the buffer, so it
  # goes away with it.
  def self.session(b)
    s = b.instance_variable_get(:@notebook_session)
    return s if s
    s = engine_factory.call
    if s.respond_to?(:load_file)
      errs = s.load_file("~/.rcalcrc")
      message("Notebook: #{errs.first}") if !errs.empty?
    end
    b.instance_variable_set(:@notebook_session, s)
  end

  def self.reset(b)
    b.instance_variable_set(:@notebook_session, nil)
  end

  def self.output_line?(l) = l.match?(OUT_RE)

  def self.cells(lines)
    cells = []
    i = 0
    while i < lines.size
      if lines[i].strip.empty?
        i += 1
        next
      end
      s = i
      i += 1 while i < lines.size && !lines[i].strip.empty?
      e = i - 1
      lc = e
      lc -= 1 while lc >= s && output_line?(lines[lc])
      cells << Cell.new(s, lc, e) if lc >= s # results without code: not a cell
    end
    cells
  end

  # The cell on line lpos: also from its results, or from the blank lines
  # under it
  def self.cell_at(cells, lpos)
    cells.reverse.find { |c| c.first <= lpos }
  end

  # Results of the code as "#> " lines ("" when nothing is shown). Stops at
  # the first error, which is shown as the last result.
  def self.evaluate(engine, code_lines)
    outs = []
    engine.chunks(code_lines) do |src|
      begin
        engine.run(src) { |r| outs << r.text }
      rescue StandardError, ScriptError => e
        outs << "#{e.class}: #{e.message.lines.first&.chomp}"
        break
      end
    end
    outs.join("\n").lines.map { |l| l = l.chomp; l.empty? ? "#>\n" : "#> #{l}\n" }.join
  end

  # [pos, old text, new text] of a cell run: its old results replaced
  def self.cell_edit(engine, lines, starts, c)
    pos = starts[c.last_code + 1]
    old = lines[(c.last_code + 1)..c.last].join
    [pos, old, evaluate(engine, lines[c.first..c.last_code])]
  end

  # Apply edits (ascending, not overlapping) as one change, in an undo step
  # of its own
  def self.apply(b, edits)
    edits = edits.reject { |_p, old, new| old == new }
    return if edits.empty?
    b.new_undo_group
    b.change do |cs|
      at = 0
      edits.each do |pos, old, new|
        cs.retain(pos - at).delete(old).insert(new)
        at = pos + old.size
      end
    end
    b.new_undo_group
    b.view&.handle_deltas
  end

  def self.line_starts(lines)
    starts = [0]
    lines.each { |l| starts << starts[-1] + l.size }
    starts
  end

  # Run the cell at the cursor; the cursor goes to the next cell
  def self.run_cell(b = vma.buf)
    lines = b.to_s.lines
    cells = cells(lines)
    c = cell_at(cells, b.lpos)
    return message("Notebook: no cell here") if c.nil?
    engine = session(b)
    starts = line_starts(lines)
    edit = cell_edit(engine, lines, starts, c)
    nxt = cells[cells.index(c) + 1]
    apply(b, [edit])
    if nxt
      b.set_pos(starts[nxt.first] + edit[2].size - edit[1].size)
    end
  rescue LoadError => e
    message("Notebook: #{e.message}")
  end

  # Run every cell in a new session, as one change
  def self.run_all(b = vma.buf)
    reset(b)
    engine = session(b)
    lines = b.to_s.lines
    starts = line_starts(lines)
    apply(b, cells(lines).map { |c| cell_edit(engine, lines, starts, c) })
  rescue LoadError => e
    message("Notebook: #{e.message}")
  end

  def self.clear(b = vma.buf)
    lines = b.to_s.lines
    starts = line_starts(lines)
    edits = cells(lines).select { |c| c.last > c.last_code }.map { |c|
      [starts[c.last_code + 1], lines[(c.last_code + 1)..c.last].join, ""]
    }
    apply(b, edits)
  end
end
end

def notebook_init
  reg_act("notebook.run_cell", proc { Vimamsa::Notebook.run_cell }, "Notebook: run the cell at the cursor")
  reg_act("notebook.run_all", proc { Vimamsa::Notebook.run_all }, "Notebook: run all cells in a new session")
  reg_act("notebook.clear", proc { Vimamsa::Notebook.clear }, "Notebook: remove all results")
  reg_act("notebook.reset", proc { Vimamsa::Notebook.reset(vma.buf); message("Notebook: new session") },
          "Notebook: new session for this buffer")
  add_keys "notebook", {
    "C , x x" => "notebook.run_cell",
    "C , x a" => "notebook.run_all",
    "C , x c" => "notebook.clear",
    "C , x r" => "notebook.reset",
  }
  vma.gui.menu.add_module_action("notebook.run_cell", "Notebook: Run Cell")
  vma.gui.menu.add_module_action("notebook.run_all", "Notebook: Run All")
end

def notebook_disable
  %w[run_cell run_all clear reset].each { |a| unreg_act("notebook.#{a}") }
  %w[x a c r].each { |k| unbindkey "C , x #{k}" }
  vma.gui.menu.remove_module_action("notebook.run_cell")
  vma.gui.menu.remove_module_action("notebook.run_all")
end
