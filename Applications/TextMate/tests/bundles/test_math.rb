require_relative 'helper'
require 'tmpdir'

class TestMathBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Math.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  def run_command (name, stdin: '', env: {})
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      full_env = {
        'HOME'              => tmp,
        'TMPDIR'            => tmp,
        'TM_BUNDLED_RUBY'   => RbConfig.ruby,
        'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
        'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
        'BASH_ENV'          => BundleSupportTest.lib('bash_init.sh'),
        'TM_BASH_INIT'      => File.join(tmp, 'none'),
        'TM_DIRECTORY'      => tmp,
        'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        'LC_CTYPE'          => 'en_US.UTF-8',
        'RUBYLIB'           => BundleSupportTest.lib(''),
      }.merge(env)
      Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
    end
  end

  def assert_command (expected, name, input)
    out, err, status = run_command(name, stdin: input)
    assert status.success?, "#{name} failed: #{err}"
    assert_empty err
    assert_equal expected, out
  end

  def test_add_numbers
    assert_command ' = 6.5', 'Add Numbers in Line / Selection', "1 + 2.5, $3"
    assert_command ' = 10', 'Add Numbers in Line / Selection', "€4 and £6.0"
    assert_command ' = -2', 'Add Numbers in Line / Selection', "3 -5"
  end

  def test_subtract_numbers
    assert_command ' = 7', 'Subtract Numbers in Line / Selection', "10 3"
    assert_command ' = 997.5', 'Subtract Numbers in Line / Selection', "1,000 2.5"
    assert_command ' = 4', 'Subtract Numbers in Line / Selection', "  $10 - 3 - 2.5 - .5\n"
    assert_command ' = 1.25', 'Subtract Numbers in Line / Selection', "3.5 2.25"
    assert_command ' = -10', 'Subtract Numbers in Line / Selection', "0 10"
  end

  def test_evaluate
    assert_command ' = 7', 'Evaluate Line / Selection', '1+2*3'
    assert_command ' = 2.5', 'Evaluate Line / Selection', '5/2'
    assert_command ' = 2000', 'Evaluate Line / Selection', '2e3'
    assert_command ' = 1234567', 'Evaluate Line / Selection', '1,234,567'
  end

  def test_evaluate_and_replace
    assert_command '.25', 'Evaluate and Replace Expression', '1/4'
    assert_command '3', 'Evaluate and Replace Expression (rounded)', '10/4+0.4'
  end

  def test_base_conversions
    assert_command 'FF', 'Decimal to Hex', '255'
    assert_command '377', 'Decimal to Octal', '255'
    assert_command '255', 'Hex to Decimal', 'ff'
    assert_command '11111111', 'Hex to Binary', 'Ff'
    assert_command 'A', 'Binary to Hex', '1010'
  end

  # bc wraps results longer than 70 characters with “\” + newline unless
  # BC_LINE_LENGTH=0.
  def test_long_results_are_not_wrapped
    assert_command '1' + '0' * 100, 'Decimal to Hex', (2**400).to_s
    assert_command (2**300).to_s(8), 'Decimal to Octal', (2**300).to_s
    assert_command '1' + '0' * 400, 'Hex to Binary', (2**400).to_s(16)
    assert_command (2**400).to_s, 'Hex to Decimal', (2**400).to_s(16)
    assert_command (2**400).to_s(16).upcase, 'Binary to Hex', (2**400).to_s(2)
    assert_command " = #{2**300 - 1}", 'Subtract Numbers in Line / Selection', "#{2**300} 1"
    assert_command " = #{2**300}", 'Evaluate Line / Selection', '2^300'
    assert_command (2**300).to_s, 'Evaluate and Replace Expression', '2^300'
    assert_command (2**300).to_s, 'Evaluate and Replace Expression (rounded)', '2^300' # exact: a power of 2
  end
end
