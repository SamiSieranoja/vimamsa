
module Vimamsa
class Converter
  def initialize(obj, type, id = nil)
    @obj = obj
    @type = type
    if id != nil
      vma.reg_conv(self, id)
    end
  end

  def apply(txt)
    if @type == :gsub
      return txt.gsub(@obj[0], @obj[1])
    elsif @type == :lambda
      return @obj.call(txt)
    end
  end
end

Converter.new(lambda { |x| x.split("\n").collect { |x| r = x.strip }.select { |y| !y.empty? }.join(" ") + "\n" }, :lambda, :joinlines)

# A selection that ends with its line end keeps it, so the last line doesn't
# merge with the next one
def keep_trailing_newline(x)
  r = yield x.chomp
  x.end_with?("\n") ? r + "\n" : r
end

Converter.new(lambda { |x| keep_trailing_newline(x) { |t| t.split("\n").sort.join("\n") } }, :lambda, :sortlines)

# Remove empty lines (also those with only spaces or tabs); the line ends of
# the others stay as they are
Converter.new(lambda { |x| x.lines.reject { |l| l.strip.empty? }.join }, :lambda, :remove_empty_lines)
Converter.new(lambda { |x| keep_trailing_newline(x) { |t| t.split("\n").reverse.join("\n") } }, :lambda, :reverse_lines)

Converter.new(lambda { |x| x.split(/\s+/).sort.join(" ") }, :lambda, :sortwords)

# Collapse runs of spaces/tabs to one space and strip trailing whitespace on
# each line. Leading indentation is kept.
Converter.new(lambda { |x| x.gsub(/^([ \t]*)(.*?)[ \t]*$/) { $1 + $2.gsub(/[ \t]+/, " ") } }, :lambda, :remove_extra_spaces)
Converter.new(lambda { |x| x.split("\n").collect { |b| b.scan(/(\d+(\.\d+)?)/).collect { |c| c[0] }.join(" ") }.join("\n") }, :lambda, :getnums_on_lines)

Converter.new(lambda { |x| x + "\n" + x.split("\n").collect { |b| b.scan(/(\d+(\.\d+)?)/).collect { |c| c[0] }.join(" ") }.join("\n") }, :lambda, :getnums_on_lines)

Converter.new(lambda { |x|
  nums = x.scan(/(\d+(\.\d+)?)/).collect { |c| c[0] }
  sum = nums.inject(0) { |sum, x| sum + x.to_f }
  x + "\n" + nums.join("+") + "=#{sum}"
}, :lambda, :sum_of_numbers)

Converter.new(lambda { |x| x.scan(/[\w\.]+@[\w\.]+/).join("\n") }, :lambda, :get_emails)

Converter.new(lambda { |x| x.scan(/https?:\/\/[^\s\])"'>]+/).join("\n") }, :lambda, :get_urls)

# Eval selection as ruby code
Converter.new(lambda { |x| b = "eval failed"; begin; b = eval(x, TOPLEVEL_BINDING); rescue; end; "#{x}\n#{b}\n" }, :lambda, :eval)

Converter.new(lambda { |x|
  items = x.split("\n").map(&:strip).reject(&:empty?)
  "\\begin{itemize}\n" + items.map { |line| "  \\item #{line}" }.join("\n") + "\n\\end{itemize}\n"
}, :lambda, :latex_itemize)

end # module Vimamsa
