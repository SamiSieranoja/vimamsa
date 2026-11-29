# The Vim that the Vim comparison tests run, or nil. Their expected values come
# from Vim (9.1), not Neovim, which has other defaults. On Debian/Ubuntu `vim`
# may point to Neovim through update-alternatives, and vim.tiny has no +eval
# (the tests call writefile and line2byte), so look at what each one is.
REAL_VIM_CANDIDATES = %w[vim vim.basic vim.nox vim.gtk3 vim.gtk vim.athena gvim].freeze

def real_vim
  return $real_vim if defined?($real_vim)
  $real_vim = REAL_VIM_CANDIDATES.find do |cmd|
    next false unless system("command -v #{cmd} >/dev/null 2>&1")
    out = IO.popen([cmd, "--version"], err: File::NULL, &:read) rescue ""
    out.start_with?("VIM - Vi IMproved") && out.include?("+eval")
  end
end

# Why the Vim comparison is skipped, for the skip message
def real_vim_missing_reason
  vim = IO.popen(["sh", "-c", "vim --version 2>/dev/null | head -1"], &:read).to_s.strip rescue ""
  return "Vim with +eval not installed (vim is #{vim})" unless vim.empty?
  "Vim with +eval not installed"
end
