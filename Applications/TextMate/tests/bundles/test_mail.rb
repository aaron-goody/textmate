require_relative 'helper'
require 'tempfile'
require 'tmpdir'
require 'fileutils'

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

  def test_quote_level
    assert_equal "> a\n> \n> > b ü\n", run_command('Quote Selection.plist', "a\n\n> b ü\n")
    assert_equal "> last", run_command('Quote Selection.plist', "last")
    assert_equal "a\n\n> b ü\n>no space\n  > indented\n", run_command('Unquote Selection.plist', "> a\n> \n> > b ü\n>no space\n  > indented\n")
    assert_equal "caf\xE9".b, run_command('Unquote Selection.plist', "> caf\xE9".b).b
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

  PARINIT = 'rTbgqR B=.,?!_A_a Q=_s>|+'

  # The par TextMate builds (Applications/par) and installs into the app’s
  # Mail.tmbundle/Support/bin. Tests use $TM_PAR if set, else a default build.
  def built_par
    candidates = [ ENV['TM_PAR'], ENV['TM_BUILD_DIR'] && File.join(ENV['TM_BUILD_DIR'], 'Applications/par/par'), *%w[ release debug ].map { |config| File.expand_path("~/build/textmate/#{config}/Applications/par/par") } ]
    candidates.compact.find { |path| File.file?(path) && File.executable?(path) }
  end

  def reformat (text)
    par = built_par
    skip 'par is not built (set TM_PAR or run ‘ninja par’)' unless par
    run_command('Reformat Quoted Text.plist', text, 'TM_PAR' => par)
  end

  def test_reformat_quoted_text_requirement
    req = item('Reformat Quoted Text.plist')['requiredCommands'].first
    assert_equal 'par', req['command']
    # No ‘variable’: TextMate would set TM_PAR to the par it finds on PATH,
    # which would then win over the bundled par.
    assert_nil req['variable']
    assert_equal %w[ $TM_PAR $TM_BUNDLE_SUPPORT/bin/par /opt/homebrew/bin/par /opt/local/bin/par /usr/local/bin/par ], req['locations']
    refute File.exist?(File.join(BUNDLE, 'Support', 'bin', 'par')), 'par is built into the app, not checked in (upstream shipped an i386/ppc binary)'
  end

  # Order: $TM_PAR, then Mail.tmbundle/Support/bin/par (built into TextMate), then par on PATH.
  def test_reformat_quoted_text_par_lookup
    Dir.mktmpdir do |dir|
      fake = lambda do |path, label|
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, "#!/bin/sh\nprintf '%s %s\\n' '#{label}' \"$PARINIT\"\n")
        File.chmod(0755, path)
        path
      end
      user    = fake.call(File.join(dir, 'user', 'my par'), 'user')
      support = File.join(dir, 'Support')
      fake.call(File.join(dir, 'path', 'par'), 'path')
      path    = "#{File.join(dir, 'path')}:#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin"

      env = { 'TM_BUNDLE_SUPPORT' => support, 'PATH' => path, 'TM_PAR' => nil }
      assert_equal "path #{PARINIT}\n", run_command('Reformat Quoted Text.plist', "> x\n", env)
      fake.call(File.join(support, 'bin', 'par'), 'bundled')
      assert_equal "bundled #{PARINIT}\n", run_command('Reformat Quoted Text.plist', "> x\n", env)
      assert_equal "user #{PARINIT}\n", run_command('Reformat Quoted Text.plist', "> x\n", env.merge('TM_PAR' => user))
    end
  end

  def test_reformat_quoted_text
    # Lines of a quote are joined and rewrapped at 72 columns.
    assert_equal "> one two three\n", reformat("> one two\n> three\n")
    long = 'Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.'
    assert_equal "> Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do\n> eiusmod tempor incididunt ut labore et dolore magna aliqua.\n", reformat("> #{long}\n")
    # q: a vacant line separates different quote levels; Q: ‘ ’, ‘>’, ‘|’ and ‘+’ quote.
    assert_equal "> > one two three\n>\n> four five\n", reformat("> > one two\n> > three\n> four five\n")
    assert_equal "| piped one two\n", reformat("| piped one\n| two\n")
    # g: sentence ends keep their two spaces.
    assert_equal "> End of sentence.  Next one here.\n", reformat("> End of sentence.  Next one\n> here.\n")
    # r: bodiless lines (a row of one repeated character) are extended to the full width.
    assert_equal "> #{'-' * 70}\n> text\n", reformat("> ---------\n> text\n")
    # T: tabs are expanded (tab stops every 8 columns).
    assert_equal ">       Tabbed text more\n", reformat(">\tTabbed text\n> more\n")
    # Paragraphs are kept apart and non-ASCII text is passed through untouched.
    assert_equal "> café über\n>\n> naïve “quotes”\n", reformat("> café\n> über\n>\n> naïve\n> “quotes”\n")
  end
end
