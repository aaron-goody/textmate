require_relative 'helper'
require 'tmpdir'

class TestSCMDiffGutterBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'SCM Diff Gutter.tmbundle')

  def git
    @git ||= ENV['PATH'].split(':').map { |dir| File.join(dir, 'git') }.find { |path| File.executable?(path) && system(path, '--version', out: File::NULL, err: File::NULL) }
  end

  # Run Update Gutter the way TextMate does after a save; a stub $TM_MATE
  # records the mark arguments it is called with.
  def update_gutter (dir, file)
    path = File.join(BUNDLE, 'Commands', 'Update Gutter on Save.tmCommand')
    code = OSX::PropertyList.load(File.binread(path))['command']
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      mate = File.join(tmp, 'mate')
      File.write(mate, "#!/bin/sh\nfor arg; do echo \"$arg\"; done >> \"$(dirname \"$0\")/mate.log\"\necho -- >> \"$(dirname \"$0\")/mate.log\"\n")
      File.chmod(0755, script, mate)
      env = {
        'HOME'                 => tmp,
        'TMPDIR'               => tmp,
        'TM_BUNDLED_RUBY'      => RbConfig.ruby,
        'TM_SUPPORT_PATH'      => BundleSupportTest::SUPPORT,
        'TM_BUNDLE_SUPPORT'    => File.join(BUNDLE, 'Support'),
        'TM_MATE'              => mate,
        'TM_GIT'               => git,
        'TM_SCM_NAME'          => 'git',
        'TM_FILEPATH'          => file,
        'TM_PROJECT_DIRECTORY' => dir,
        'PATH'                 => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        'LC_CTYPE'             => 'en_US.UTF-8',
      }
      _, err, status = Open3.capture3(env, script, chdir: tmp, unsetenv_others: true)
      assert status.success?, err
      assert_empty err
      File.read(File.join(tmp, 'mate.log')).split("--\n").map { |call| call.split("\n") }
    end
  end

  def test_marks_added_and_changed_lines
    skip 'git not found' unless git
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'f ü.txt')
      File.write(file, "one\ntwo\nthree\nfour\n")
      git_env = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      [ %w[ -c init.defaultBranch=master init -q ], %w[ add . ], %w[ -c user.name=T -c user.email=t@example.com commit -q -m init ] ].each do |args|
        assert system(git_env, git, *args, chdir: dir), "git #{args.join(' ')} failed"
      end

      File.write(file, "zero\none\nTWO\nthree\nfour\nfive\n")
      added, changed = update_gutter(dir, file)

      support = File.join(BUNDLE, 'Support')
      assert_equal "--clear-mark=#{support}/Added Template.pdf", added[0]
      assert_equal "--set-mark=#{support}/Changed Template.pdf", changed[1]
      assert_equal %w[ --line=1 --line=6 ], added.grep(/\A--line=/)
      assert_equal %w[ --line=3 ], changed.grep(/\A--line=/)
      assert_equal file, added.last
    end
  end
end
