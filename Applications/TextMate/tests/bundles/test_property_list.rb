require_relative 'helper'
require 'tempfile'
require 'time'

# Property List bundle: Support/bin/pretty_plist (Ruby, replaces an x86_64
# binary) converts XML/binary property lists to old-style ASCII for the
# “Convert to Old-Style ASCII” and “Import Binary Property List” commands.
class TestPropertyList < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'Property List.tmbundle')
  PRETTY  = File.join(BUNDLE, 'Support', 'bin', 'pretty_plist')
  PLUTIL  = '/usr/bin/plutil'

  require File.join(BUNDLE, 'Support', 'lib', 'ascii_plist')

  def env
    {
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
      'TZ'                => 'UTC',
    }
  end

  # Runs a command of the bundle the way TextMate does.
  def run_command (name, stdin)
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', name)))
    Tempfile.create('tm_command') do |f|
      f.write(item['command'])
      f.close
      File.chmod(0700, f.path)
      Open3.capture3(env, [ f.path, f.path ], stdin_data: stdin, binmode: true)
    end
  end

  def pretty (data)
    out, err, status = Open3.capture3(env, [ PRETTY, PRETTY ], stdin_data: data, binmode: true)
    assert status.success?, err
    assert_empty err
    out.force_encoding('UTF-8')
  end

  def plutil (format, data)
    skip 'plutil not found' unless File.executable?(PLUTIL)
    out, err, status = Open3.capture3(PLUTIL, '-convert', format, '-o', '-', '-', stdin_data: data, binmode: true)
    assert status.success?, err
    out
  end

  def blob (bytes)
    res = bytes.b
    res.blob = true
    res
  end

  XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
    	<key>name</key><string>Hello "World"	tab\\back</string>
    	<key>key1</key><string>plain</string>
    	<key>10</key><string>ten</string>
    	<key>9</key><string>nine</string>
    	<key>with space</key><string>x</string>
    	<key>a.b-c</key><string>dots</string>
    	<key>-lead</key><string>dash</string>
    	<key></key><string>empty key</string>
    	<key>emptystr</key><string></string>
    	<key>uni</key><string>Æble ✓ 😀 &#xE000; &#x200B; &#x7F; &#x1B; &#x1; line
    two</string>
    	<key>int</key><integer>-42</integer>
    	<key>big</key><integer>9223372036854775807</integer>
    	<key>real</key><real>3.25</real>
    	<key>t</key><true/>
    	<key>f</key><false/>
    	<key>date</key><date>2024-01-02T03:04:05Z</date>
    	<key>data</key><data>AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=</data>
    	<key>edata</key><data></data>
    	<key>earr</key><array/>
    	<key>edict</key><dict/>
    	<key>arr</key><array><string>a</string><integer>1</integer><string>b c</string></array>
    	<key>arr1</key><array><dict><key>k</key><string>v</string></dict></array>
    	<key>arr2</key><array><dict><key>k</key><string>v</string></dict><dict><key>k</key><string>w</string></dict></array>
    	<key>nested</key><dict><key>x</key><array><array><string>deep</string></array></array><key>y</key><dict><key>z</key><dict><key>q</key><string>r</string><key>s</key><string>t</string></dict></dict></dict>
    	<key>single</key><dict><key>only</key><string>one</string></dict>
    	<key>longarr</key><array><string>aaaaaaaaaaaaaaaaaaaa</string><string>bbbbbbbbbbbbbbbbbbbbbbbb</string><string>cccccccccccccccccccccc</string><string>dddddddddddddddddddddd</string><string>eeeeeeeeeeeeeeeeeeeeeeeeee</string><string>ffffffffffffffff</string></array>
    	<key>quote'</key><string>it's</string>
    	<key>arrdicts</key><array><dict><key>a</key><string>1</string><key>b</key><string>2</string></dict><string>x</string></array>
    </dict>
    </plist>
  XML

  # Output of the original pretty_plist binary for XML (TZ=UTC), except for
  # the deliberate differences: the empty key is quoted, the real is not
  # truncated, and non-printable characters use \U escapes (not \x) so that
  # CoreFoundation can read the result.
  EXPECTED = <<~'PLIST'
    {	"" = "empty key";
    	"-lead" = "dash";
    	9 = "nine";
    	10 = "ten";
    	a.b-c = "dots";
    	arr = ( "a", 1, "b c" );
    	"arr1" = ( { k = "v"; } );
    	"arr2" = (
    		{	k = "v"; },
    		{	k = "w"; },
    	);
    	arrdicts = (
    		{	a = "1";
    			b = "2";
    		},
    		"x",
    	);
    	big = 9223372036854775807;
    	data = <00010203 04050607 08090A0B 0C0D0E0F 10111213 14151617 18191A1B 1C1D1E1F>;
    	date = @2024-01-02 03:04:05 +0000;
    	earr = ( );
    	edata = <>;
    	edict = { };
    	emptystr = "";
    	f = :false;
    	int = -42;
    	"key1" = "plain";
    	longarr = ( "aaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbbbbbbbbbb", "cccccccccccccccccccccc", "dddddddddddddddddddddd",
    		"eeeeeeeeeeeeeeeeeeeeeeeeee", "ffffffffffffffff"
    	);
    	name = "Hello \"World\"\ttab\\back";
    	nested = {
    		x = ( ( "deep" ) );
    		y = {
    			z = {
    				q = "r";
    				s = "t";
    			};
    		};
    	};
    	"quote'" = "it's";
    	real = 3.25;
    	single = { only = "one"; };
    	t = :true;
    	uni = "Æble ✓ 😀 \UE000 \U200B \U007F \033 \U0001 line\ntwo";
    	"with space" = "x";
    }
  PLIST

  def test_xml_matches_original_formatting
    assert_equal EXPECTED, pretty(XML)
  end

  def test_binary_input
    assert_equal EXPECTED, pretty(plutil('binary1', XML))
  end

  def test_old_style_input
    assert_equal "{\tb = ( \"1\", \"2\" );\n\tc = \"d\";\n}\n", pretty('{ c = d; b = (1, 2); }')
  end

  def test_files_as_arguments
    Tempfile.create([ 'test', '.plist' ]) do |f|
      f.write(XML)
      f.close
      out, err, status = Open3.capture3(env, [ PRETTY, PRETTY ], f.path)
      assert status.success?, err
      assert_equal EXPECTED, out.force_encoding('UTF-8')
    end
  end

  def test_errors
    out, err, status = Open3.capture3(env, [ PRETTY, PRETTY ], stdin_data: '')
    refute status.success?
    assert_empty out
    assert_match(/empty property list/, err)

    out, err, status = Open3.capture3(env, [ PRETTY, PRETTY ], stdin_data: '{ a = ')
    refute status.success?
    assert_empty out
    refute_empty err
  end

  # plutil -lint’s verdict, without the name of the temporary file.
  def test_validate_command
    out, err, status = run_command('Validate PLIST.plist', XML)
    assert status.success?, err
    assert_empty err
    assert_equal "OK\n", out

    out, err, status = run_command('Validate PLIST.plist', "<plist><dict><key>a</key></dict></plist>")
    assert status.success?, err
    assert_empty err
    assert_match(/\A\(.* line 1\)\n\z/, out) # e.g. “(Value missing for key inside <dict> at line 1)”
  end

  def test_convert_command
    out, err, status = run_command('Convert to Old-Style ASCII.plist', XML)
    assert status.success?, err
    assert_equal EXPECTED, out.force_encoding('UTF-8')
  end

  def test_import_binary_command
    out, err, status = run_command('Import Binary Property List.tmCommand', plutil('binary1', XML))
    assert status.success?, err
    out.force_encoding('UTF-8')
    assert out.start_with?("// !!! BINARY PROPERTY LIST WARNING !!!\n")
    assert out.end_with?("//\n" + EXPECTED)
  end

  def test_scalars
    assert_equal '"plain"', AsciiPlist.pretty_string('plain')
    assert_equal ':true', AsciiPlist.pretty(true, 0, false, false)
    assert_equal ':false', AsciiPlist.pretty(false, 0, false, false)
    assert_equal '-7', AsciiPlist.pretty(-7, 0, false, false)
    assert_equal '18446744073709551615', AsciiPlist.pretty(2**64 - 1, 0, false, false)
    assert_equal '2', AsciiPlist.pretty(2.0, 0, false, false)
    assert_equal '0.1', AsciiPlist.pretty(0.1, 0, false, false)
    assert_equal '<>', AsciiPlist.pretty(blob(''), 0, false, false)
    assert_equal '<DEADBEEF 01>', AsciiPlist.pretty(blob("\xDE\xAD\xBE\xEF\x01"), 0, false, false)
    assert_equal '"sym"', AsciiPlist.pretty(:sym, 0, false, false)
    assert_raises(ArgumentError) { AsciiPlist.generate(Object.new) }
  end

  def test_dates_use_local_time
    with_tz('America/New_York') do
      assert_equal "@2024-07-01 08:00:00 -0400\n", AsciiPlist.generate(Time.utc(2024, 7, 1, 12))
    end
    with_tz('UTC') do
      assert_equal "@2024-07-01 12:00:00 +0000\n", AsciiPlist.generate(Time.utc(2024, 7, 1, 12))
    end
  end

  def with_tz (tz)
    old, ENV['TZ'] = ENV['TZ'], tz
    yield
  ensure
    ENV['TZ'] = old
  end

  def test_escaping
    {
      "a\"b"        => '"a\"b"',
      "a\\b"        => '"a\\\\b"',
      "\t\n\r\f"    => '"\t\n\r\f"',
      "\0\e"        => '"\000\033"',
      "\x01\x1F\x7F" => '"\U0001\U001F\U007F"',
      "\u{85}\u{AD}" => '"\U0085\U00AD"',
      "\u{FEFF}\u{200E}" => '"\UFEFF\U200E"',
      "\u{E000}\u{F8FF}" => '"\UE000\UF8FF"',
      "\u{FFFE}"    => '"\UFFFE"',
      "it's"        => %q{"it's"},
      "Æ ✓ 😀 é"    => '"Æ ✓ 😀 é"',
      "e\u{301}"    => "\"e\u{301}\"",
      "\u{F0000}"   => "\"\u{F0000}\"",
    }.each do |str, expected|
      assert_equal expected, AsciiPlist.pretty_string(str), str.inspect
    end
    # Invalid UTF-8 is scrubbed rather than raising
    assert_equal "\"a\u{FFFD}\"", AsciiPlist.pretty_string("a\xFF".b)
  end

  def test_keys
    {
      'abc' => 'abc', 'A_b' => 'A_b', '_x' => '_x', 'a.b-c' => 'a.b-c', '123' => '123', '007' => '007',
      'a1' => '"a1"', '-a' => '"-a"', '.a' => '".a"', 'a b' => '"a b"', '' => '""', 'Ü' => '"Ü"', '1a' => '"1a"',
      'a=b' => '"a=b"', 'a;b' => '"a;b"', 'a"b' => '"a\"b"',
    }.each do |key, expected|
      assert_equal expected, AsciiPlist.pretty_key(key), key.inspect
    end
  end

  def test_key_order
    dict = { 'b' => 1, '10' => 1, 'B' => 1, '2' => 1, 'a' => 1, '_' => 1, 'Ä' => 1, '01' => 1 }
    keys = AsciiPlist.generate(dict).scan(/^\{?\t(\S+) =/).flatten
    assert_equal %w[ 01 2 10 B _ a b "Ä" ], keys
  end

  def test_layout
    assert_equal "( )\n", AsciiPlist.generate([])
    assert_equal "{ }\n", AsciiPlist.generate({})
    assert_equal "( \"a\" )\n", AsciiPlist.generate([ 'a' ])
    assert_equal "{ a = \"b\"; }\n", AsciiPlist.generate({ 'a' => 'b' })
    assert_equal "( ( ( ) ) )\n", AsciiPlist.generate([ [ [] ] ])
    assert_equal "( { a = ( 1, 2 ); } )\n", AsciiPlist.generate([ { 'a' => [ 1, 2 ] } ])
    assert_equal "(\n\t( 1 ),\n\t( 2 ),\n)\n", AsciiPlist.generate([ [ 1 ], [ 2 ] ])
    assert_equal "{\ta = 1;\n\tb = {\n\t\tc = ( 1, 2 );\n\t\td = ( );\n\t};\n}\n", AsciiPlist.generate({ 'a' => 1, 'b' => { 'c' => [ 1, 2 ], 'd' => [] } })
    assert_equal "{\ta = (\n\t\t{\tb = 1;\n\t\t\tc = 2;\n\t\t},\n\t\t3,\n\t);\n}\n", AsciiPlist.generate({ 'a' => [ { 'b' => 1, 'c' => 2 }, 3 ] })
  end

  def test_long_arrays_wrap
    items = (1..40).map { |i| format('item%02d', i) }
    lines = AsciiPlist.generate({ 'k' => items, 'x' => 1 }).lines
    assert lines.first.start_with?("{\tk = ( \"item01\", \"item02\", ")
    assert_equal "\t);\n", lines[-3]
    lines[1..-4].each { |line| assert line.start_with?("\t\t\"item") }
    assert lines[0..-4].all? { |line| line.bytesize < 100 }
  end

  # Old-style output read back by CoreFoundation gives the same strings,
  # data and structure (old-style has no numbers, booleans or dates).
  def test_round_trip_through_plutil
    skip 'plutil not found' unless File.executable?(PLUTIL)
    obj = {
      'strings' => [ '', 'plain', 'with space', "quote \" and \\ backslash", "tab\tnew\nline\rcr\fff", "esc\e ctl\x01\x1F\x7F",
                     "c1 \u{85} fmt \u{200B}\u{FEFF}", "pua \u{E000}\u{F8FF}", "unicode Æble ✓ é e\u{301} 日本語", "astral 😀 \u{1F600} \u{F0000}", "it's" ],
      'keys'    => { '' => 'empty', '1' => 'one', '01' => 'zero one', 'a b' => 'space', 'Ünï' => 'unicode', 'a"b' => 'quote', 'k-1.x' => 'mixed' },
      'data'    => [ blob(''), blob("\x00"), blob((0..255).map(&:chr).join), blob('x' * 1000) ],
      'nested'  => [ [ [ 'deep' ] ], { 'a' => { 'b' => { 'c' => [ {}, [], { 'd' => 'e' } ] } } }, [ { 'x' => 'y', 'z' => 'w' }, 'v' ] ],
      'long'    => (1..50).map { |i| "string number #{i}" },
    }
    ascii = AsciiPlist.generate(obj)
    assert_equal obj, OSX::PropertyList.load(plutil('xml1', ascii))
    assert_equal obj, OSX::PropertyList.load(ascii)
  end

  # XML → pretty_plist → plutil gives back the XML with scalars as strings.
  def test_round_trip_of_xml_through_command
    stringify = lambda do |obj|
      case obj
      when Hash   then obj.to_h { |k, v| [ k, stringify.(v) ] }
      when Array  then obj.map(&stringify)
      when String then obj
      when Float  then obj.to_s
      else obj.to_s
      end
    end
    xml = XML.sub(%r{\t<key>t</key>.*?\t<key>data</key>}m, "\t<key>data</key>")
    expected = stringify.(OSX::PropertyList.load(xml))
    assert_equal expected, OSX::PropertyList.load(plutil('xml1', pretty(xml)))
  end
end
