require "tmpdir"

# demo.txt (Help ▸ Install demo, install_demo_files): every link in it leads
# somewhere once it is copied with DEMO_FILES, and the keys it names exist
class TestDemoFile < VmaTest
  SRC = File.expand_path("..", __dir__)

  def test_links_resolve_in_the_installed_copy
    Dir.mktmpdir("vma_demo") do |d|
      DEMO_FILES.each { |f| FileUtils.cp(File.join(SRC, f), d) }
      open_new_file(File.join(d, "demo.txt"))
      b = vma.buf
      seen = []
      text = b.to_s
      text.to_enum(:scan, /⟦[^⟧\n]*⟧|[\w.\-]+:\d+\b|https?:\/\/\S+/).map { Regexp.last_match }.each do |m|
        t = m[0]
        next if t.start_with?("⟦~/") # the user's own config
        next if t.start_with?("⟦img:") # checked below
        b.set_pos(m.begin(0) + 1)
        word, type = b.get_cur_nonwhitespace_word
        seen << [t, type]
        case type
        when :sh then assert_eq "ls -la", hpt_parse_sh(word[1])[:command], t
        when :help then assert(word == "keybindings" || HELP_PAGES.include?(word), t)
        when :url then assert t.start_with?("https://"), t
        when :linepointer, :textfile, :hpt_link
          f = word.is_a?(Array) ? word[0] : word
          assert File.exist?(f), "#{t}: #{f}"
          assert File.realpath(f).start_with?(File.realpath(d)), "#{t} resolves in the demo dir, not #{f}"
        else assert false, "#{t}: no link (#{type.inspect})"
        end
      end
      types = seen.map(&:last)
      %i[sh help url linepointer].each { |k| assert types.include?(k), "a #{k} link: #{seen.inspect}" }
      # images: files that are copied too
      b.to_s.scan(/⟦img:([^⟧]+)⟧/).flatten.each { |f| assert File.exist?(File.join(d, f)), f }
    end
  end

  def test_keys_named_are_bound
    text = File.read(File.join(SRC, "demo.txt"))
    { ", /" => "style.markup.toggle", ", t b" => "style.bold", ", t i" => "style.italic",
      ", t e" => "style.button.edit", "ctrl-s" => "buf.save" }.each do |k, action|
      assert text.include?("⦁#{k}⦁"), "demo.txt names #{k}"
      mode = action == "style.bold" || action == "style.italic" ? "V" : "C"
      bound = vma.kbd.bindings.find { |x| x[:mode] == mode && x[:keys].join(" ") == k }
      assert_eq action, bound && bound[:action], "#{mode} #{k}"
    end
    # ", t <num>": a heading of that level
    assert text.include?("⦁, t <num>"), "demo.txt names , t <num>"
    (1..4).each do |n|
      bound = vma.kbd.bindings.find { |x| x[:mode] == "C" && x[:keys].join(" ") == ", t #{n}" }
      assert_eq "style.line.h#{n}", bound && bound[:action], "C , t #{n}"
    end
  end
end
