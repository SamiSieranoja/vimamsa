require "tmpdir"

# Files without an extension get their language from the "#!" line
# (Buffer#shebang_language), e.g. a script named "build" starting with
# "#!/usr/bin/env ruby".
class TestShebangLanguage < VmaTest
  def lang_of(name, text)
    Dir.mktmpdir { |dir|
      path = "#{dir}/#{name}"
      File.write(path, text)
      b = open_new_file(path)
      drain_idle
      begin
        return [b.lang, b.view.buffer.language&.id]
      ensure
        vma.buffers.close_buffer(b.id)
      end
    }
  end

  def test_env_ruby
    assert_eq ["ruby", "ruby"], lang_of("myscript", "#!/usr/bin/env ruby\nputs 1\n")
  end

  def test_direct_path_and_options
    assert_eq ["ruby", "ruby"], lang_of("a", "#!/usr/bin/ruby -w\nputs 1\n")
    assert_eq ["sh", "sh"], lang_of("b", "#!/bin/bash -e\necho 1\n")
    assert_eq ["python3", "python3"], lang_of("c", "#!/usr/bin/env python3\nprint(1)\n")
  end

  def test_env_with_options
    assert_eq ["ruby", "ruby"], lang_of("d", "#!/usr/bin/env -S ruby --disable-gems\nputs 1\n")
  end

  def test_no_shebang_no_language
    assert_eq [nil, nil], lang_of("plain", "just some words\n")
    assert_eq [nil, nil], lang_of("unknown", "#!/usr/bin/env frobnicate\n")
  end

  def test_extension_wins_over_shebang
    assert_eq "python3", lang_of("x.py", "#!/usr/bin/env ruby\n")[0]
  end
end
