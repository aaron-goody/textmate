require_relative 'helper'
require 'tempfile'

# Mail bundle: the text filters, run the way TextMate runs commands.
class TestMail < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Mail.tmbundle')

  def item (name)
    OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', name)))
  end

  # Like TextMate: commands without a shebang run in bash after bash_init.sh.
  def run_command (name, stdin, env = {})
    code = item(name)['command']
    code = "#!/bin/bash\n[[ -f \"${TM_SUPPORT_PATH}/lib/bash_init.sh\" ]] && . \"${TM_SUPPORT_PATH}/lib/bash_init.sh\"\n\n" + code unless code.start_with?('#!')
    env = {
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
      'LANG'              => 'en_US.UTF-8',
    }.merge(env)
    Tempfile.create('tm_command') do |f|
      f.write(code)
      f.close
      File.chmod(0700, f.path)
      out, err, status = Open3.capture3(env, [ f.path, f.path ], stdin_data: stdin, binmode: true)
      assert status.success?, "#{name} failed: #{err}"
      assert_empty err
      out.force_encoding('UTF-8')
    end
  end

  def test_decode_quoted_printables
    assert_equal "Æble – caf\u{E9} long line\nnext", run_command('Decode Quoted Printables.tmCommand', "=C3=86ble =E2=80=93 caf=C3=A9 long =\nline\nnext")
    # Non-ASCII text mixed with escapes
    assert_equal "ü and ü", run_command('Decode Quoted Printables.tmCommand', "ü and =C3=BC")
  end

  def test_base64
    text = "Hello, wörld! ✓\n" * 10
    encoded = run_command('Encode Base 64 Line : Selection.plist', text)
    assert_equal [ text ].pack('m'), encoded
    assert_equal text, run_command('Decode Base 64 Line : Selection.plist', encoded)
  end

  def test_unwrap_paragraphs
    input = <<~TEXT
      This is a
      wrapped paragraph.

      > Quoted text
      > that wraps
      >> deeper
      >> quote
      after
    TEXT
    expected = <<~TEXT
      This is a wrapped paragraph.

      > Quoted text that wraps
      >> deeper quote
      after
    TEXT
    assert_equal expected, run_command('Unwrap Paragraphs.plist', input)
    assert_equal "one line\n", run_command('Unwrap Paragraphs.plist', "one\nline")
  end

  def test_reformat_quoted_text_finds_par
    req = item('Reformat Quoted Text.plist')['requiredCommands'].first
    assert_equal 'par', req['command']
    assert_equal 'TM_PAR', req['variable']
    assert_includes req['locations'], '/opt/homebrew/bin/par'
    refute File.exist?(File.join(BUNDLE, 'Support', 'bin', 'par')), 'no prebuilt par (it was i386/ppc)'

    par = [ *ENV['PATH'].split(':').map { |dir| File.join(dir, 'par') }, *req['locations'] ].find { |path| File.executable?(path) }
    skip 'par is not installed' unless par
    out = run_command('Reformat Quoted Text.plist', "> one two\n> three\n", 'TM_PAR' => par)
    assert_equal "> one two three\n", out
  end
end
