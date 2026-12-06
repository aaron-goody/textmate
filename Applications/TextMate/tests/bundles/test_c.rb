require_relative 'helper'
require 'tmpdir'
require 'fileutils'

# Runs the C bundle’s Ruby-based commands and Support scripts the way
# TextMate does: command text as an executable script, Bundle Support’s bin
# and the bundle’s Support/bin on PATH, TM_BUNDLED_RUBY set.
class TestCBundle < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'C.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @mate = File.join(@dir, 'mate')
    File.write(@mate, "#!/bin/sh\n")
    File.chmod(0755, @mate)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def env (extra = {})
    {
      'PATH'              => "#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{File.join(SUPPORT, 'bin')}:#{ENV['PATH']}",
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_BUNDLE_SUPPORT' => SUPPORT,
      'TM_MATE'           => @mate,
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle/Support/web-themes'),
      'HOME'              => @dir,
    }.merge(extra)
  end

  def run_command (file, stdin: '', env: {})
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))
    script = File.join(@dir, 'command')
    File.write(script, item['command'])
    File.chmod(0755, script)
    Open3.capture3(env(env), script, stdin_data: stdin, chdir: @dir)
  end

  def have_clang?
    @have_clang = system('xcrun', '--find', 'clang', out: File::NULL, err: File::NULL) if @have_clang.nil?
    @have_clang
  end

  def test_toggle_include
    out, err, status = run_command('Toggle System:Local Include.tmCommand', stdin: '"foo/bar.h"')
    assert status.success?, err
    assert_equal '<foo/bar.h>', out
    out, = run_command('Toggle System:Local Include.tmCommand', stdin: '<stdio.h>')
    assert_equal '"stdio.h"', out
  end

  def test_insert_call_to_constructors
    out, err, status = run_command('Insert Call to Constructors.tmCommand',
      stdin: %{Foo (std::vector<int> const& v, int n = int(3), Bar* bar) })
    assert status.success?, err
    assert_empty err
    assert_equal ': v(v), n(n), bar(bar)', out
  end

  def test_fold_unfold
    out, err, status = run_command('Fold:Unfold Code.tmCommand', stdin: "if (a) {\n\tfoo(); // call\n\tbar();\n}\n")
    assert status.success?, err
    assert_equal 'if (a) { foo(); /* call*/ bar(); }', out

    out, err, status = run_command('Fold:Unfold Code.tmCommand', stdin: 'if (a) { foo(); bar(); }',
      env: { 'TM_SOFT_TABS' => 'YES', 'TM_TAB_SIZE' => '2' })
    assert status.success?, err
    assert_equal "if (a)\n{\n  foo();\n  bar();\n}", out
  end

  def test_library_completion_single_candidate
    out, err, status = run_command('C Library Completions.tmCommand',
      env: { 'TM_CURRENT_LINE' => '  n = strlen', 'TM_LINE_INDEX' => '12' })
    assert status.success?, err
    assert_equal '(${1:const char * __s})$0', out
  end

  # TM_LINE_INDEX is a byte offset: non-ASCII text before the caret must not
  # shift the word we complete.
  def test_library_completion_after_non_ascii
    line = 'ünïcødé = strlen'
    out, err, status = run_command('C & C++ Library Completions.tmCommand',
      env: { 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => line.bytesize.to_s })
    assert status.success?, err
    assert_equal '(${1:const char * __s})$0', out
  end

  def test_library_completion_no_match
    _, err, status = run_command('C Library Completions.tmCommand',
      env: { 'TM_CURRENT_LINE' => 'zzzqqq', 'TM_LINE_INDEX' => '6' })
    assert_equal 206, status.exitstatus
    assert_equal 'No completion available', err
  end

  def test_headers_help
    out, err, status = Open3.capture3(env, File.join(SUPPORT, 'bin', 'headers'), '--help')
    assert status.success?, err
    assert_match(/\Aheaders: find include headers\n/, out.sub(/\A== Synopsis\n\n/, ''))
    assert_match(/-p\/--prefix «string»/, out)
  end

  def test_headers_user_domain
    skip 'clang not available' unless have_clang?
    FileUtils.mkdir_p(File.join(@dir, 'proj', 'mylib'))
    File.write(File.join(@dir, 'proj', 'mylib', 'thing.h'), '')
    File.write(File.join(@dir, 'proj', 'mylib', 'other.hpp'), '')
    out, err, status = Open3.capture3(env('TM_SCOPE' => 'source.c'), File.join(SUPPORT, 'bin', 'headers'),
      '-p', 'mylib/', '-d', 'user', '-C', File.join(@dir, 'proj'))
    assert status.success?, err
    assert_equal "mylib/other.hpp\nmylib/thing.h", out

    out, err, status = Open3.capture3(env('TM_SCOPE' => 'source.c'), File.join(SUPPORT, 'bin', 'headers'),
      '-s', 'thing.h', '-d', 'user', '-C', File.join(@dir, 'proj'))
    assert status.success?, err
    assert_equal File.join(@dir, 'proj', 'mylib', 'thing.h'), out
  end

  def test_headers_system
    skip 'clang not available' unless have_clang?
    out, err, status = Open3.capture3(env('TM_SCOPE' => 'source.c'), File.join(SUPPORT, 'bin', 'headers'), '-s', 'stdio.h')
    assert status.success?, err
    assert_match(%r{/stdio\.h\z}, out)
  end

  def test_system_header_completion
    skip 'clang not available' unless have_clang?
    out, err, status = run_command('System Header Completion.tmCommand', stdin: '<stdi',
      env: { 'TM_SCOPE' => 'source.c', 'TM_DIRECTORY' => @dir })
    assert status.success?, err
    assert_match(/\A<stdi.*\$\{1\|.*\bo\.h\b.*\|\}>|\A<stdio\.h\$0>/, out)
  end

  def test_insert_missing_includes
    skip 'man pages for printf not available' unless system('man -w -S 2:3 printf >/dev/null 2>&1')
    mark = [0xFFFC].pack('U')
    src = "// test\n#include <stdlib.h>\n\nint main () {\n\tprintf(\"$x\");#{mark}\n}\n"
    out, err, status = Open3.capture3(env, File.join(SUPPORT, 'bin', 'insert_missing_includes.rb'), stdin_data: src)
    assert status.success?, err
    # printf(3)'s synopsis also lists <stdarg.h> (for vprintf and friends)
    assert_equal "// test\n#include <stdlib.h>\n\n#include <stdio.h>\n#include <stdarg.h>\nint main () {\n\tprintf(\"\\$x\");${0}\n}\n", out
  end

  def test_run
    skip 'clang not available' unless have_clang?
    path = File.join(@dir, 'hello.c')
    File.write(path, %{int main () { printf("hello from c\\n"); return 0; }\n})
    out, err, status = run_command('Run.tmCommand', env: { 'TM_SCOPE' => 'source.c', 'TM_FILEPATH' => path,
      'TM_FILENAME' => 'hello.c', 'TM_DISPLAYNAME' => 'hello.c', 'TM_DIRECTORY' => @dir, 'TMPDIR' => @dir })
    assert status.success?, err
    assert_match(/hello from c/, out)
    assert_match(/Program exited with code #0/, out)
  end
end
