#!/usr/bin/ruby
# Usage:
#   run_tests.rb                          # run all tests in tests/
#   run_tests.rb tests/test_foo.rb        # run specific file
#   run_tests.rb TestFooClass             # run specific class (all files)
#   run_tests.rb tests/test_foo.rb TestFooClass  # specific class from specific file
#   run_tests.rb foo,bar,baz              # run tests/test_foo.rb, test_bar.rb, test_baz.rb
#   run_tests.rb test_random_edit duration=60   # pass duration option to stress test
#   run_tests.rb perf_startup ref=HEAD~10 runs=7 # startup time vs an older commit
#   run_tests.rb --headless               # invisible window (xvfb-run, or Broadway if
#                                         # xvfb not installed); does not disturb
#                                         # normal use; e2e kbd tests skip

USAGE = <<~TXT
  Usage: ruby exe/run_tests.rb [--headless] [TESTS...] [CLASSES...] [OPTIONS...]

  Runs vimamsa's integration tests inside one editor instance.

  TESTS (any number; none = all tests/test_*.rb except the excluded ones):
    tests/test_foo.rb     a test file, by path
    foo  or  test_foo     shorthand for tests/test_foo.rb
    foo,bar               several shorthands

  CLASSES:
    TestFoo               only run test classes with this name

  OPTIONS:
    --headless            invisible display (xvfb-run, or GTK Broadway if
                          xvfb is not installed); e2e keyboard tests skip
    duration=N            test_random_edit: run time in seconds
    ref=REF               test_perf_startup: commit to compare with
    runs=N                test_perf_startup: startups per version
    -h, --help            show this help

  Excluded from the default set (run them by name): test_random_edit,
  test_notepad_bindings, test_vim_bindings, test_perf_startup,
  test_demo_replay. Named with other files, test_vim_bindings and
  test_notepad_bindings each run in a process of their own.

  Env: VMA_USER_DIR (test config dir, default ~/.config/vimamsa-test),
  VMA_UPDATE_DOC=1 (regenerate generated docs), VMA_E2E_DICTATION=1,
  VMA_E2E_INTERACTIVE=1. More: doc/test_commands.md
TXT

if (ARGV & ["-h", "--help"]).any?
  puts USAGE
  exit 0
end

require "ripl/multi_line"
require "tempfile"
require "pathname"

ENV["GTK_THEME"] = "Adwaita:light"

selfpath = __FILE__
selfpath = File.readlink(selfpath) if File.lstat(selfpath).symlink?
scriptdir = File.expand_path(File.dirname(selfpath) + "/..")

# Relative to this script, not the current directory: started from elsewhere
# (or from an AppImage) a "./lib" there must not be picked up.
$LOAD_PATH.unshift(File.join(scriptdir, "lib"))
$LOAD_PATH.unshift(File.join(scriptdir, "ext"))
begin
  gem_spec = Gem::Specification.find_by_name("vimamsa")
  $LOAD_PATH.unshift(File.join(gem_spec.gem_dir, "ext", "vmaext")) if gem_spec
rescue Gem::MissingSpecError
end

raw_args     = ARGV.dup.reject { |a| a == "--test" }

# --headless: run on an invisible display instead of the desktop. No window
# appears and focus is not touched, so tests can run in the background during
# normal use. E2E virtual-keyboard tests detect this and skip (uinput events
# go to the real seat, not to a headless display).
#
# Preferred backend: xvfb-run (private X server per run, auto display
# allocation and teardown). Fallback: GTK's Broadway backend (no extra
# packages, but a fixed shared display :9).
if raw_args.delete("--headless")
  if system("which xvfb-run > /dev/null 2>&1")
    # Re-exec self under a private Xvfb server. GTK must take the x11 backend
    # and not the real Wayland session. xvfb-run exits with our exit code.
    ENV["GDK_BACKEND"] = "x11"
    ENV.delete("WAYLAND_DISPLAY")
    # No window manager there: tests that need one skip (VMA_HEADLESS)
    ENV["VMA_HEADLESS"] = "xvfb"
    exec("xvfb-run", "-a", "-s", "-screen 0 1600x1000x24",
         RbConfig.ruby, File.expand_path(selfpath), *(ARGV - ["--headless"]))
  end
  require "socket"
  # Display :9 listens on broadway10.socket (broadwayd numbers sockets display+1).
  # A killed broadwayd leaves its socket file behind; a new daemon then fails to
  # bind and the app hangs connecting to the dead socket — so probe it and clean up.
  sock = File.join(ENV["XDG_RUNTIME_DIR"] || "/run/user/#{Process.uid}", "broadway10.socket")
  broadwayd_alive = false
  if File.socket?(sock)
    begin
      UNIXSocket.new(sock).close
      broadwayd_alive = true # reuse the running daemon
    rescue SystemCallError
      File.unlink(sock)
    end
  end
  unless broadwayd_alive
    bpid = Process.spawn("gtk4-broadwayd", ":9", :out => "/dev/null", :err => "/dev/null")
    Process.detach(bpid)
    at_exit do
      begin
        Process.kill("TERM", bpid)
      rescue Errno::ESRCH, Errno::EPERM
      end
    end
    sleep 0.5 # let broadwayd create its socket before GTK connects
  end
  ENV["GDK_BACKEND"] = "broadway"
  ENV["BROADWAY_DISPLAY"] = ":9"
  ENV["VMA_HEADLESS"] = "broadway"
end

test_files   = raw_args.select { |a| a.end_with?(".rb") && File.file?(a) }
class_filter = raw_args.select { |a| a.match?(/\A[A-Z]/) }

# Parse key=value options (e.g. duration=60)
raw_args.each do |a|
  $vma_test_duration = $1.to_i if a =~ /\Aduration=(\d+)\z/
  $vma_test_ref = $1 if a =~ /\Aref=(\S+)\z/   # test_perf_startup
  $vma_test_runs = $1.to_i if a =~ /\Aruns=(\d+)\z/
end

# Expand comma-separated shorthand: "foo,bar" -> tests/test_foo.rb, tests/test_bar.rb
# Accepts both "foo" and "test_foo" as shorthand for tests/test_foo.rb.
# Anything not recognized stops the run: silently ignoring a mistyped name
# would fall back to running the whole default set.
unknown = []
raw_args.each do |a|
  if a.end_with?(".rb")
    unknown << a if !File.file?(a)
    next
  end
  next if a.match?(/\A[A-Z]/)
  if a.match?(/\A\w+=/)
    unknown << a if a !~ /\A(duration|runs)=\d+\z|\Aref=\S+\z/
    next
  end
  a.split(",").each do |name|
    name = name.strip.sub(/\Atest_/, "")
    path = File.join(scriptdir, "tests", "test_#{name}.rb")
    File.file?(path) ? test_files << path : unknown << name
  end
end
if unknown.any?
  warn "run_tests.rb: unknown argument or test file: #{unknown.join(", ")} (see --help)"
  exit 2
end

if test_files.empty?
  test_files = Dir[File.join(scriptdir, "tests", "test_*.rb")].sort
  # test_random_edit: stress test, run explicitly.
  # test_notepad_bindings / test_vim_bindings: load alternative keybinding
  # schemes, which would corrupt bindings for later test files in the
  # shared process.
  # test_perf_startup: starts the editor a dozen times (about a minute).
  # test_demo_replay: plays the demos against their records, an extra test.
  excluded = ["test_random_edit.rb", "test_notepad_bindings.rb", "test_vim_bindings.rb", "test_perf_startup.rb",
              "test_demo_replay.rb"]
  test_files.reject! { |f| excluded.include?(File.basename(f)) }
end

# test_vim_bindings / test_notepad_bindings load their keymap when the file is
# loaded, before any test runs, so every other file in the same process would
# run with it. Named together with other files, each of them runs in its own
# process (with the same options and display), the rest in one more, and the
# result is failed if any part failed.
own_process = ["test_vim_bindings.rb", "test_notepad_bindings.rb"]
alone = test_files.select { |f| own_process.include?(File.basename(f)) }.uniq
if alone.any? && test_files.uniq.size > 1
  rest = test_files.uniq - alone
  opts = raw_args.select { |a| a.match?(/\A[A-Z]/) || a.match?(/\A\w+=/) }
  groups = (rest.empty? ? [] : [rest]) + alone.map { |f| [f] }
  results = groups.map do |files|
    puts ">> Running #{files.map { |f| File.basename(f) }.join(", ")} in its own process"
    $stdout.flush
    [files, system(RbConfig.ruby, File.expand_path(selfpath), *opts, *files)]
  end
  failed = results.reject { |_f, ok| ok }
  puts "=" * 50
  results.each { |files, ok| puts "  #{ok ? "ok    " : "FAILED"} #{files.map { |f| File.basename(f) }.join(", ")}" }
  puts "=" * 50
  exit(failed.empty? ? 0 : 1)
end

$vma_test_class_filter = class_filter.empty? ? nil : class_filter

# Tests must not read or write the real user config (~/.config/vimamsa): the
# user's settings.rb/custom.rb would change editor behaviour, and test runs
# should not leave backups, sessions, etc. behind there. Point the config/data
# directory at an isolated location dedicated to tests (override with
# VMA_USER_DIR). See vma_user_dir/get_dot_path in editor.rb.
$vma_user_dir = File.expand_path(ENV["VMA_USER_DIR"] || "~/.config/vimamsa-test")

# VMA_TEST_APP: run the tests with another build of the editor, e.g. an
# AppImage's AppRun (run_tests_vm.rb --appimage), instead of loading this
# checkout's code. The class filter goes along in VMA_TEST_CLASSES (only
# builds that read it use it; duration=/ref=/runs= don't). exe/vimamsa --test
# sets no exit code, so pass/fail comes from the last "Results:" line.
if !ENV["VMA_TEST_APP"].to_s.empty?
  app = ENV["VMA_TEST_APP"]
  # VMA_TEST_APP itself is not passed on: the editor doesn't use it, and in
  # an AppImage it points into the AppImage (test_bundling.rb checks that
  # nothing else does)
  env = { "VMA_TEST_APP" => nil }
  env["VMA_TEST_CLASSES"] = class_filter.join(",") if !class_filter.empty?
  puts ">> Running the tests with #{app}"
  $stdout.flush
  ok = false
  IO.popen(env, [app, "--user-dir", $vma_user_dir, "--test", *test_files], err: [:child, :out]) { |io|
    io.each_line { |l|
      print l
      $stdout.flush
      ok = l.match?(/Results: \d+ passed, 0 failed/) if l.include?("Results:")
    }
  }
  exit(ok ? 0 : 1)
end

ARGV.replace(["--test"] + test_files)

require "vimamsa"
include Vimamsa
$vmag = Vimamsa::VMAgui.new()
$vmag.run

# GTK has quit and the results are printed. Exit without normal teardown:
# StrIdx's C++ indexing threads race with static destructors at exit and can
# segfault after a fully successful run (timing-dependent, seen under
# --headless). exit! skips at_exit, so stop our broadwayd explicitly first.
STDOUT.flush
if defined?(bpid) && bpid
  begin
    Process.kill("TERM", bpid)
  rescue Errno::ESRCH, Errno::EPERM
  end
end
exit!($vma_tests_ok == false ? 1 : 0)
