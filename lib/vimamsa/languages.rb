module Vimamsa
# Syntax highlighting languages (GtkSourceView .lang files): the ones GTK
# has, lang/, and the dirs modules add. Modules can also pick a language
# from a file's first line (a header), before the file name is looked at:
#
#   Languages.add_dir(File.join(__dir__, "lang"))
#   Languages.add_detector(:notebook) { |first_line| "rocktave" if first_line =~ /\A# rocktave/ }
#   Languages.remove_detector(:notebook)
module Languages
  @dirs = []
  @detectors = {}

  def self.dirs = [ppath("lang/")] + @dirs

  def self.add_dir(dir)
    dir = File.join(File.expand_path(dir), "")
    @dirs << dir unless @dirs.include?(dir)
  end

  def self.remove_dir(dir)
    @dirs.delete(File.join(File.expand_path(dir), ""))
  end

  # A new LanguageManager that finds them all (its search path can be set
  # only before it is first used)
  def self.manager
    lm = GtkSource::LanguageManager.new
    lm.set_search_path(lm.search_path + dirs)
    lm
  end

  def self.add_detector(key, &blk)
    @detectors[key] = blk
  end

  def self.remove_detector(key)
    @detectors.delete(key)
  end

  # The language id a detector gives for this first line, or nil
  def self.detect(first_line)
    @detectors.each_value { |d|
      id = (d.call(first_line.to_s) rescue nil)
      return id if id
    }
    nil
  end
end
end
