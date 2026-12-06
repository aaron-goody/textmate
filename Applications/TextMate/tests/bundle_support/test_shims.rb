require_relative 'helper'
require 'tmpdir'

# bin/tmruby runs TM_BUNDLED_RUBY; ruby18/ruby20 forward to it, and ruby18
# drops the Ruby 1.8-only -K/-U flags.
class TestRubyShims < Minitest::Test
  BIN = File.join(BundleSupportTest::SUPPORT, 'bin')

  def setup
    @dir  = Dir.mktmpdir
    @fake = File.join(@dir, 'fake-ruby')
    File.write(@fake, "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done\n")
    File.chmod(0755, @fake)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def run_shim (shim, *args, ruby: @fake, env: {})
    path = File.join(BIN, shim)
    Open3.capture3(env.merge('TM_BUNDLED_RUBY' => ruby), [ path, path ], *args) # array form: never use a shell
  end

  def argv_of (shim, *args)
    out, err, status = run_shim(shim, *args)
    assert status.success?, err
    out.lines(chomp: true)
  end

  def test_tmruby_forwards_arguments
    assert_equal [ '-w', '-e', 'puts 1', 'a b' ], argv_of('tmruby', '-w', '-e', 'puts 1', 'a b')
  end

  def test_tmruby_without_bundled_ruby
    _out, err, status = run_shim('tmruby', ruby: '')
    assert_equal 127, status.exitstatus
    assert_match(/bundled Ruby was not found/, err)
  end

  # What a user of chruby, `bundle exec` etc. has in their environment to
  # configure their own Ruby. None of it is meant for the embedded Ruby.
  USER_RUBY_ENV = {
    'RUBYOPT'          => '-rbundler/setup',
    'RUBYLIB'          => '/nonexistent/lib',
    'RUBYPATH'         => '/nonexistent/bin',
    'GEM_HOME'         => '/nonexistent/gems',
    'GEM_PATH'         => '/nonexistent/gems:/nonexistent/more',
    'RUBYGEMS_GEMDEPS' => '-',
    'BUNDLE_GEMFILE'   => '/nonexistent/Gemfile',
    'BUNDLE_BIN_PATH'  => '/nonexistent/bundle',
    'BUNDLE_PATH'      => '/nonexistent/bundle',
    'BUNDLER_SETUP'    => '/nonexistent/bundler/setup',
    'BUNDLER_VERSION'  => '1.0',
    'RUBY_BOX'         => '1',
  }

  def test_tmruby_hides_the_users_ruby_environment
    File.write(@fake, "#!/bin/sh\n/usr/bin/env\n")
    kept = { 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TM_RUBY' => '/nonexistent/ruby', 'SOME_VARIABLE' => 'a b' }

    %w[ tmruby ruby18 ruby20 ].each do |shim|
      out, err, status = run_shim(shim, env: USER_RUBY_ENV.merge(kept))
      assert status.success?, err
      lines = out.lines(chomp: true)

      (USER_RUBY_ENV.keys - [ 'RUBYLIB' ]).each do |name|
        refute_includes lines, "#{name}=#{USER_RUBY_ENV[name]}", shim
        assert_includes lines, "TMRUBY_ORIG_#{name}=#{USER_RUBY_ENV[name]}", shim
      end
      assert_includes lines, 'RUBYOPT=-rtmruby_env', shim
      assert lines.any? { |line| line.start_with?('RUBYLIB=') && line.end_with?('/private/tmruby:/nonexistent/lib') }, shim
      kept.merge('TM_BUNDLED_RUBY' => @fake).each { |name, value| assert_includes lines, "#{name}=#{value}", shim }
    end
  end

  def test_tmruby_ignores_the_users_ruby_environment_with_real_ruby
    out, err, status = run_shim('tmruby', '-w', '-e', 'print Gem.path.grep(/nonexistent/).size, $LOAD_PATH.grep(/tmruby/).size', ruby: RbConfig.ruby, env: USER_RUBY_ENV)
    assert status.success?, err
    assert_equal '00', out
    assert_empty err
  end

  # Processes started by a tmruby script (e.g. the user’s Ruby) get the
  # user’s environment back, and nothing tmruby added.
  def test_tmruby_restores_the_users_ruby_environment_for_child_processes
    out, err, status = run_shim('tmruby', '-w', '-e', 'print IO.popen(["/usr/bin/env"], &:read)', ruby: RbConfig.ruby, env: USER_RUBY_ENV)
    assert status.success?, err
    lines = out.lines(chomp: true)
    USER_RUBY_ENV.each { |name, value| assert_includes lines, "#{name}=#{value}" }
    assert_empty lines.grep(/\ATMRUBY_ORIG_/)

    out, err, status = run_shim('tmruby', '-w', '-e', 'print IO.popen(["/usr/bin/env"], &:read)', ruby: RbConfig.ruby, env: USER_RUBY_ENV.transform_values { nil })
    assert status.success?, err
    assert_empty out.lines.grep(/\A(?:RUBYOPT|RUBYLIB|GEM_HOME|TMRUBY_ORIG_\w+)=/)
  end

  def test_ruby20_forwards_arguments
    assert_equal [ '-w', 'script.rb' ], argv_of('ruby20', '-w', 'script.rb')
  end

  def test_ruby18_strips_kcode_flags
    assert_equal [ '-w', '-e', 'x', 'a', '-K' ], argv_of('ruby18', '-wKU', '-e', 'x', 'a', '-K')
    assert_equal [ 'script.rb', '-U' ], argv_of('ruby18', '-KU', 'script.rb', '-U')
    assert_equal [], argv_of('ruby18', '-Ku')
    assert_equal [ '-w', '--', '-K' ], argv_of('ruby18', '-w', '--', '-K')
  end

  def test_ruby18_runs_real_ruby
    out, err, status = run_shim('ruby18', '-wKU', '-e', 'print __ENCODING__', ruby: RbConfig.ruby)
    assert status.success?, err
    assert_equal 'UTF-8', out
    assert_empty err
  end
end
