require_relative 'helper'
require 'tmpdir'

# Runs the Make bundle’s commands the way TextMate does: the command text as
# an executable script, Bundle Support’s bin on PATH, TM_BUNDLED_RUBY set.
class TestMakeBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Make.tmbundle')

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @log = File.join(@dir, 'mate.log')
    @mate = File.join(@dir, 'mate')
    File.write(@mate, "#!/bin/sh\necho \"$@\" >> '#{@log}'\n")
    File.chmod(0755, @mate)
    @project = File.join(@dir, 'project')
    Dir.mkdir(@project)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def env (extra = {})
    {
      'PATH'                 => "#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{ENV['PATH']}",
      'TM_BUNDLED_RUBY'      => RbConfig.ruby,
      'TM_BUNDLE_SUPPORT'    => File.join(BUNDLE, 'Support'),
      'TM_MATE'              => @mate,
      'TM_PROJECT_DIRECTORY' => @project,
      'TM_DIRECTORY'         => @project,
      'TM_THEME_PATH'        => File.join(BundlesTest::DIR, 'Themes.tmbundle/Support/web-themes'),
      'HOME'                 => @dir,
    }.merge(extra)
  end

  def run_command (file, extra_env = {})
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))
    script = File.join(@dir, 'command')
    File.write(script, item['command'])
    File.chmod(0755, script)
    Open3.capture3(env(extra_env), script, chdir: @dir)
  end

  def have_make?
    system('make', '--version', out: File::NULL, err: File::NULL)
  end

  def test_no_makefile
    out, err, status = run_command('Build.tmCommand')
    assert status.success?, err
    assert_match(/No Makefile found/, out)
  end

  def test_find_makefile_path_walks_up
    sub = File.join(@project, 'a', 'b')
    FileUtils.mkdir_p(sub)
    File.write(File.join(@project, 'a', 'Makefile'), "all:\n")
    code = %{require ENV['TM_BUNDLE_SUPPORT'] + '/lib/make.rb'; print find_makefile_path}
    out, err, status = Open3.capture3(env('TM_DIRECTORY' => sub), RbConfig.ruby, '-w', '-e', code)
    assert status.success?, err
    assert_equal File.join(@project, 'a', 'Makefile'), out
  end

  def test_make_txmt_link
    src = File.join(@project, 'main.c')
    File.write(src, "int main () { }\n")
    code = %{require ENV['TM_BUNDLE_SUPPORT'] + '/lib/make.rb'; print make_txmt_link([#{@project.dump}], 'main.c', '3', '7', 'main.c:3:7:', ' error: oops <x>')}
    out, err, status = Open3.capture3(env, RbConfig.ruby, '-w', '-e', code)
    assert status.success?, err
    assert_equal %{<a href="txmt://open?url=file://#{src}&line=3&column=7" title="main.c">main.c:3:7:</a>&nbsp;error: oops &lt;x><br>\n}, out
    assert_equal "--line=3:7 --set-mark=error: error: oops <x> #{src}\n", File.read(@log)
  end

  def test_build_links_errors
    skip 'make not available' unless have_make?
    File.write(File.join(@project, 'main.c'), "x\n")
    File.write(File.join(@project, 'Makefile'), "all:\n\t@echo 'main.c:1:2: error: bad thing' >&2; false\n")
    out, err, status = run_command('Build.tmCommand')
    assert status.success?, err
    assert_match(/Making “default”/, out)
    assert_match(%r{<a href="txmt://open\?url=file://#{Regexp.escape(@project)}/main.c&line=1&column=2"}, out)
    assert_match(/Program exited with code #2/, out)
    assert_match(/--set-mark=error:/, File.read(@log))
  end

  def test_run_target
    skip 'make not available' unless have_make?
    File.write(File.join(@project, 'Makefile'), "run:\n\t@echo ran-it\n")
    out, err, status = run_command('Run.tmCommand')
    assert status.success?, err
    assert_match(/Making “run”/, out)
    assert_match(/ran-it/, out)
    assert_match(/Program exited with code #0/, out)
  end
end
