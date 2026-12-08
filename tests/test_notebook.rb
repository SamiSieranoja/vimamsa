require "tmpdir"
# modules/notebook: Jupyter-style cells evaluated with rocktave. Most tests
# use a stand-in engine (plain Ruby eval) so they run where rocktave isn't
# installed; test_rocktave uses the real one when it is found.
class TestNotebook < VmaTest
  # The engine interface the module uses (Rcalc::Session): chunks and run.
  # One chunk per line; a line ending with ";" shows nothing.
  class FakeEngine
    R = Struct.new(:text)
    def initialize = @b = Object.new.instance_eval { binding }
    def chunks(lines, &blk) = lines.reject { |l| l.strip.empty? }.each(&blk)
    def run(src)
      v = @b.eval(src)
      yield R.new(v.to_s) unless src.rstrip.end_with?(";")
    end
  end

  def setup_module
    load ppath("modules/notebook/notebook_info.rb")
    load ppath("modules/notebook/notebook.rb")
    notebook_init unless vma.actions.include?("notebook.run_cell")
  end

  def with_fake
    setup_module
    old = Vimamsa::Notebook.engine_factory
    Vimamsa::Notebook.engine_factory = proc { FakeEngine.new }
    Vimamsa::Notebook.reset(vma.buf)
    yield
  ensure
    Vimamsa::Notebook.engine_factory = old
    Vimamsa::Notebook.reset(vma.buf)
  end

  def set_text(t)
    act "buf.insert_txt(#{t.chomp.inspect})" # a new buffer is "\n"
    vma.buf.set_pos(0)
  end

  def test_info_structure
    load ppath("modules/notebook/notebook_info.rb")
    assert notebook_info[:name].is_a?(String)
    assert_eq true, notebook_info[:no_restart]
  end

  def test_run_cell_writes_results_and_moves_on
    with_fake do
      set_text("x = 2\nx * 3\n\ny = x + 1;\ny\n")
      keys ", x x"
      assert_buf "x = 2\nx * 3\n#> 2\n#> 6\n\ny = x + 1;\ny\n"
      assert_pos 5, 0
      # the session carries x over
      keys ", x x"
      assert_buf "x = 2\nx * 3\n#> 2\n#> 6\n\ny = x + 1;\ny\n#> 3\n"
    end
  end

  def test_rerun_replaces_results
    with_fake do
      set_text("1 + 1\n#> old\n#> older\n\n5\n")
      vma.buf.set_pos(vma.buf.to_s.index("older")) # from a result line
      act "notebook.run_cell"
      assert_buf "1 + 1\n#> 2\n\n5\n"
      # one undo step back
      act "undo.last"
      assert_buf "1 + 1\n#> old\n#> older\n\n5\n"
    end
  end

  def test_error_stops_the_cell
    with_fake do
      set_text("1\nfoo_undefined\n2\n")
      act "notebook.run_cell"
      lines = vma.buf.to_s.lines
      assert_eq "#> 1\n", lines[3]
      assert lines[4].start_with?("#> NameError: "), lines[4]
      assert_eq 5, lines.size
    end
  end

  def test_run_all_new_session_and_clear
    with_fake do
      set_text("# a comment cell\n\na = 10\n#> stale\n\na / 4\n")
      act "notebook.run_cell" # the comment cell: nothing shown
      vma.buf.instance_variable_get(:@notebook_session).run("a = 99;") {}
      act "notebook.run_all"
      assert_buf "# a comment cell\n\na = 10\n#> 10\n\na / 4\n#> 2\n"
      act "undo.last"
      assert_buf "# a comment cell\n\na = 10\n#> stale\n\na / 4\n"
      act "undo.redo"
      act "notebook.clear"
      assert_buf "# a comment cell\n\na = 10\n\na / 4\n"
    end
  end

  # , x l: one line; results right under it, the cursor to the next code line
  def test_run_line
    with_fake do
      set_text("a = 2\nb = a * 5\nb + 1\n")
      keys ", x l"
      assert_buf "a = 2\n#> 2\nb = a * 5\nb + 1\n"
      assert_pos 2, 0
      keys ", x l"
      assert_buf "a = 2\n#> 2\nb = a * 5\n#> 10\nb + 1\n"
      assert_pos 4, 0
      # again on a line with results: they are replaced
      vma.buf.instance_variable_get(:@notebook_session).run("a = 7;") {}
      vma.buf.set_pos(vma.buf.to_s.index("b = a"))
      keys ", x l"
      assert_buf "a = 2\n#> 2\nb = a * 5\n#> 35\nb + 1\n"
      # the cell: the line results go, all results under the cell
      keys ", x x"
      assert_buf "a = 2\nb = a * 5\nb + 1\n#> 2\n#> 10\n#> 11\n"
      act "notebook.clear"
      assert_buf "a = 2\nb = a * 5\nb + 1\n"
    end
  end

  def test_run_line_not_on_code
    with_fake do
      set_text("1\n#> 1\n\n2\n")
      vma.buf.set_pos(vma.buf.to_s.index("#>"))
      act "notebook.run_line"
      assert_buf "1\n#> 1\n\n2\n"
      vma.buf.set_pos(vma.buf.to_s.index("\n\n") + 1)
      act "notebook.run_line"
      assert_buf "1\n#> 1\n\n2\n"
    end
  end

  # An input over several lines (here: until the brackets close) runs whole
  class BracketEngine < FakeEngine
    def incomplete?(src) = src.count("[") > src.count("]")
    # as Rcalc::Session#chunks: lines joined while the input isn't complete
    def chunks(lines)
      acc = +""
      lines.each { |l| acc << l; next if incomplete?(acc); yield acc unless acc.strip.empty?; acc = +"" }
      yield acc unless acc.strip.empty?
    end
  end

  def test_run_line_multiline_input
    setup_module
    old = Vimamsa::Notebook.engine_factory
    Vimamsa::Notebook.engine_factory = proc { BracketEngine.new }
    Vimamsa::Notebook.reset(vma.buf)
    set_text("x = [1,\n 2]\nx.sum\n")
    act "notebook.run_line"
    assert_buf "x = [1,\n 2]\n#> [1, 2]\nx.sum\n"
    assert_pos 3, 0
  ensure
    Vimamsa::Notebook.engine_factory = old
    Vimamsa::Notebook.reset(vma.buf)
  end

  # --- highlighting (lang/rocktave.lang) ---

  def notebook_file(dir, name, text)
    f = File.join(dir, name)
    File.write(f, text)
    open_new_file(f)
    vma.buf
  end

  def test_header_selects_the_language
    setup_module
    assert Vimamsa::Languages.manager.get_language("rocktave"), "rocktave.lang not found"
    Dir.mktmpdir("vma_nb") do |d|
      assert_eq "rocktave", notebook_file(d, "calc.txt", "# rocktave\n1 + 1\n").lang
      assert_eq "rocktave", notebook_file(d, "script", "#!/usr/bin/env rcalc.rb\n2/3\n").lang
      assert_eq "hyperplaintext", notebook_file(d, "plain.txt", "1 + 1\n# rocktave later\n").lang
    end
  end

  # Added or removed header: on save; module off: the usual language again
  def test_header_on_save_and_module_off
    setup_module
    Dir.mktmpdir("vma_nb") do |d|
      b = notebook_file(d, "n.txt", "x = 1\n")
      assert_eq "hyperplaintext", b.lang
      b.insert_chars(0, "# rocktave\n")
      b.save
      assert_eq "rocktave", b.lang
      b.delete_chars(0, "# rocktave\n".size)
      b.save
      assert_eq "hyperplaintext", b.lang
      b.insert_chars(0, "# rocktave\n")
      b.save
      notebook_disable
      assert_eq "hyperplaintext", b.lang
      assert_eq nil, Vimamsa::Languages.detect("# rocktave")
      notebook_init
      assert_eq "rocktave", b.lang
    end
  end

  # Code (Ruby), results, error results and comments are told apart
  def test_highlight_contexts
    setup_module
    Dir.mktmpdir("vma_nb") do |d|
      t = "# rocktave\n# a note\nx = 2/3\n#> 0.6667\nfoo\n#> NameError: undefined\n"
      b = notebook_file(d, "h.txt", t)
      vbuf = b.view.buffer
      vbuf.ensure_highlight(vbuf.start_iter, vbuf.end_iter)
      classes = ->(str, off = 1) {
        it = vbuf.get_iter_at(offset: t.index(str) + off)
        %w[rocktave-header rocktave-result comment].select { |c|
          vbuf.respond_to?(:iter_has_context_class?) ? vbuf.iter_has_context_class?(it, c) : vbuf.iter_has_context_class(it, c)
        }
      }
      assert classes.("# rocktave").include?("rocktave-header"), classes.("# rocktave").inspect
      assert_eq ["comment"], classes.("# a note", 3)
      assert_eq [], classes.("x = 2/3")
      assert_eq ["rocktave-result"], classes.("#> 0.6667", 4)
      assert_eq ["rocktave-result"], classes.("#> NameError", 4)
    end
  end

  def test_keys_unbound_on_disable
    setup_module
    notebook_disable
    assert !vma.actions.include?("notebook.run_cell")
    assert vma.kbd.bindings.none? { |x| x[:keys].join(" ") == ", x x" }
  ensure
    notebook_init
  end

  # The real engine, when rocktave is found (ROCKTAVE_DIR, or installed)
  def test_rocktave
    setup_module
    cnf.notebook.rocktave_dir = ENV["ROCKTAVE_DIR"] if ENV["ROCKTAVE_DIR"]
    begin
      Vimamsa::Notebook.load_rocktave
    rescue LoadError, StandardError => e
      skip "rocktave not available (#{e.class})"
    end
    Vimamsa::Notebook.reset(vma.buf)
    set_text("A = [4 1; 2 3];\nA.sum\n\n2/3\ne^(i*pi) + 1\n")
    act "notebook.run_all"
    t = vma.buf.to_s
    assert t.include?("A.sum\n#> 10\n"), t
    assert t.include?("#> 0.6667\n"), t
    assert t.include?("#> 0 + 0i\n"), t
  ensure
    Vimamsa::Notebook.reset(vma.buf)
  end
end
