require_relative 'helper'
require 'tmpdir'

# Commands with a `#!/bin/sh` shebang must be POSIX sh: /bin/sh is not
# always bash (it can be switched to dash or zsh), and bash in POSIX mode
# still differs. Bash features need `#!/bin/bash`.
class TestShellSources < Minitest::Test
  BASHISMS = {
    '[[ ]]'      => /(?:^|[\s;&|(])\[\[\s/,
    '(( ))'      => /(?:^|[\s;&|])\(\(/,
    '<<<'        => /<<</,
    '&>'         => /&>/,
    'function'   => /^\s*function\s+\w+/,
    '${var//…}'  => /\$\{\w+\/\//,
  }

  def sh_scripts
    BundlesTest::BUNDLES.flat_map do |bundle|
      Dir.glob(File.join(bundle, '{Commands,DragCommands,Macros}', '*')).filter_map do |path|
        code = OSX::PropertyList.load(File.binread(path))['command'] rescue next
        [ "#{BundlesTest.name(bundle)}/#{File.basename(path)}", code ] if code.to_s.start_with?("#!/bin/sh\n", "#!/bin/sh ")
      end
    end
  end

  def test_no_bashisms_in_sh_commands
    refute_empty sh_scripts
    found = sh_scripts.flat_map do |label, code|
      BASHISMS.filter_map { |name, re| "#{label}: #{name}" if code.match?(re) }
    end
    assert_empty found
  end

  # egrep/fgrep print an “obsolescent” warning (GNU grep) and may go away.
  def test_no_egrep
    found = BundlesTest::BUNDLES.flat_map do |bundle|
      Dir.glob(File.join(bundle, '**', '*')).select do |path|
        File.file?(path) && !path.include?('/function-docs/') && File.binread(path).match?(/(?<![\w-])[ef]grep\b/n)
      end
    end
    assert_empty found
  end

  def test_sh_commands_parse_in_dash
    skip '/bin/dash not found' unless File.executable?('/bin/dash')
    Dir.mktmpdir do |dir|
      bad = sh_scripts.filter_map do |label, code|
        path = File.join(dir, 'script')
        File.write(path, code)
        _, err, status = Open3.capture3('/bin/dash', '-n', path)
        "#{label}: #{err}" unless status.success?
      end
      assert_empty bad
    end
  end
end
