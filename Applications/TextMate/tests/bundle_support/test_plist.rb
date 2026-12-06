require_relative 'helper'
require 'stringio'
require 'tempfile'
require BundleSupportTest.lib('osx/plist')

# OSX::PropertyList is the pure Ruby replacement for the plist.bundle C
# extension. Where possible, /usr/bin/plutil (CoreFoundation) is the oracle.
class TestPlist < Minitest::Test
  PLUTIL = '/usr/bin/plutil'

  # The fixture from the C extension’s own test suite.
  XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple Computer//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>string!</key>
      <string>indeedy</string>
      <key>bar</key>
      <array>
        <integer>1</integer>
        <integer>2</integer>
        <integer>3</integer>
      </array>
      <key>foo</key>
      <dict>
        <key>correct?</key>
        <true/>
        <key>pi</key>
        <real>3.14159265</real>
        <key>random</key>
        <data>
        I0VniQ==
        </data>
        <key>today</key>
        <date>2005-04-28T06:32:56Z</date>
      </dict>
    </dict>
    </plist>
  XML

  def fixture
    random = "\x23\x45\x67\x89".b
    random.blob = true
    {
      'string!' => 'indeedy',
      'bar'     => [ 1, 2, 3 ],
      'foo'     => {
        'correct?' => true,
        'pi'       => 3.14159265,
        'random'   => random,
        'today'    => Time.gm(2005, 4, 28, 6, 32, 56),
      }
    }
  end

  # A structure exercising everything the writer has to get right.
  def complex
    data = (0..255).map(&:chr).join.b
    data.blob = true
    empty_data = ''.b
    empty_data.blob = true
    deep = data
    12.times { deep = [ deep ] }
    {
      'Zebra' => 'upper case sorts first', 'apple' => '<&>"\'',
      'é' => 'unicode key', '日本語' => 'キー', '🎉' => "emoji \u{1F600} and combining é",
      'ints'   => [ 0, 1, -1, 2**31, -2**31 - 1, 2**63 - 1, -2**63 ],
      'reals'  => [ 0.0, -0.0, 0.1, 1.0, 1e20, 1e-7, 3.14159265, 123456789012.5, -2.5e-300, Float::INFINITY, -Float::INFINITY ],
      'bools'  => [ true, false ],
      'dates'  => [ Time.gm(2001), Time.gm(1970), Time.gm(2038, 1, 19, 3, 14, 8), Time.gm(1901, 12, 13) ],
      'empty'  => [ {}, [], '', empty_data ],
      'data'   => data,
      'deep'   => deep,
      'text'   => "line 1\nline 2\ttabbed\r\n  indented  ",
    }
  end

  def plutil (format, input)
    out, err, status = Open3.capture3(PLUTIL, '-convert', format, '-o', '-', '-', stdin_data: input, binmode: true)
    assert status.success?, err
    out
  end

  def load (*args)
    OSX::PropertyList.load(*args)
  end

  # ===========
  # = Reading =
  # ===========

  def test_load_xml
    plist, format = load(XML, true)
    assert_equal fixture, plist
    assert_equal :xml1, format
    assert plist['foo']['random'].blob?
    refute plist['string!'].blob?
    assert_equal Encoding::BINARY, plist['foo']['random'].encoding
    assert_equal Encoding::UTF_8, plist['string!'].encoding
    assert_kind_of Time, plist['foo']['today']
    assert plist['foo']['today'].utc?
  end

  def test_load_without_format_returns_object
    assert_equal fixture, load(XML)
    assert_equal fixture, load(XML, false)
  end

  def test_load_io
    assert_equal [ fixture, :xml1 ], load(StringIO.new(XML), true)
    Tempfile.create([ 'test', '.plist' ]) do |f|
      f.write(XML)
      f.flush
      assert_equal fixture, File.open(f.path) { |io| load(io) }
      assert_equal fixture, load(File.new(f.path, File::RDWR | File::CREAT))
    end
    IO.popen([ 'cat' ], 'r+') do |io|
      io.write(XML)
      io.close_write
      assert_equal fixture, load(io)
    end
  end

  def test_load_binary
    binary = plutil('binary1', XML)
    assert binary.start_with?('bplist00')
    plist, format = load(binary, true)
    assert_equal fixture, plist
    assert_equal :binary1, format
    assert plist['foo']['random'].blob?
    assert_equal fixture, load(StringIO.new(binary))
  end

  def test_load_openstep
    assert_equal [ { 'foo' => 'bar' }, :openstep ], load('{foo = bar; }', true)
    assert_equal [ 'foo', :openstep ], load('foo', true) # sources < 6 characters
    assert_equal 'foo', load('foo')
    assert_equal %w[ a b ], load('( a, b, )')
  end

  def test_load_openstep_full
    plist = load(<<~'PLIST')
      // A comment
      {
        unquoted = some.path/with:chars-and_more$;
        quoted   = "with spaces; and = signs";
        escapes  = "tab\tnewline\nquote\"backslash\\octal\101unicode\U00e9";
        utf8     = "日本語 é 🎉";
        numbers  = ( 1, 2.5, -3 ); /* old-style plists have no numbers */
        data     = <0fbd77 1f>;
        nested   = { empty = { }; list = ( ); "" = "empty key"; };
      }
    PLIST
    assert_equal 'some.path/with:chars-and_more$', plist['unquoted']
    assert_equal 'with spaces; and = signs', plist['quoted']
    assert_equal "tab\tnewline\nquote\"backslash\\octalAunicodeé", plist['escapes']
    assert_equal '日本語 é 🎉', plist['utf8']
    assert_equal Encoding::UTF_8, plist['utf8'].encoding
    assert_equal %w[ 1 2.5 -3 ], plist['numbers']
    assert_equal "\x0F\xBD\x77\x1F".b, plist['data']
    assert plist['data'].blob?
    assert_equal({ 'empty' => {}, 'list' => [], '' => 'empty key' }, plist['nested'])
  end

  def test_load_strings_file_format
    assert_equal({ 'a' => 'b', 'c d' => 'e' }, load(%{"a" = "b";\n"c d" = "e";\n}))
  end

  def test_load_tm_dialog_style
    # What tm_dialog/$DIALOG commands typically return
    plist = load(%{{\n\treturnArgument = "Choice";\n\treturnButton = OK;\n\tselectedIndex = 3;\n\tresult = { returnArgument = 2; };\n}})
    assert_equal({ 'returnArgument' => 'Choice', 'returnButton' => 'OK', 'selectedIndex' => '3', 'result' => { 'returnArgument' => '2' } }, plist)
  end

  def test_load_xml_markup
    plist = load(<<~XML)
      <?xml version="1.0" encoding="UTF-8"?>
      <!-- leading comment -->
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <!-- comment between entries -->
        <key>entities</key>
        <string>&lt;&gt;&amp;&quot;&apos;&#65;&#x42;&#x1F389;</string>
        <key>cdata</key>
        <string><![CDATA[<raw> & ]]>tail</string>
        <key>whitespace</key>
        <string>  keep
        me  </string>
        <key>empty</key>
        <string/>
        <key/>
        <string>empty key</string>
        <key>e1</key><dict/>
        <key>e2</key><array/>
        <key>e3</key><data/>
        <key>hex</key><integer>0x1F</integer>
        <key>neg</key><integer> -42 </integer>
        <key>big</key><integer>9223372036854775807</integer>
        <key>nan</key><real>nan</real>
        <key>inf</key><real>-infinity</real>
        <key>closed</key><true></true>
      </dict>
      </plist>
    XML
    assert_equal %{<>&"'AB🎉}, plist['entities']
    assert_equal '<raw> & tail', plist['cdata']
    assert_equal "  keep\n  me  ", plist['whitespace']
    assert_equal '', plist['empty']
    assert_equal 'empty key', plist['']
    assert_equal({}, plist['e1'])
    assert_equal [], plist['e2']
    assert plist['e3'].blob?
    assert_equal 31, plist['hex']
    assert_equal(-42, plist['neg'])
    assert_equal 2**63 - 1, plist['big']
    assert plist['nan'].nan?
    assert_equal(-Float::INFINITY, plist['inf'])
    assert_equal true, plist['closed']
  end

  def test_load_xml_without_header
    assert_equal({ 'a' => [ 1 ] }, load('<plist><dict><key>a</key><array><integer>1</integer></array></dict></plist>'))
  end

  def test_load_xml_other_encodings
    latin1 = %{<?xml version="1.0" encoding="ISO-8859-1"?>\n<plist version="1.0"><string>caf\xE9</string></plist>}.b
    assert_equal 'café', load(latin1)
    utf16 = "﻿<?xml version=\"1.0\" encoding=\"UTF-16\"?>\n<plist version=\"1.0\"><string>日本</string></plist>".encode('UTF-16LE')
    assert_equal [ '日本', :xml1 ], load(utf16.b, true)
  end

  def test_load_utf8_bom_and_binary_encoding_input
    assert_equal({ 'é' => 'ü' }, load("\xEF\xBB\xBF<plist><dict><key>é</key><string>ü</string></dict></plist>".b))
    assert_equal({ 'é' => 'ü' }, load('{ "é" = "ü"; }'.b))
  end

  def test_load_unicode_round_trip
    strings = [ 'é', "é", '日本語', '🎉👍🏽', "​", 'Ω≈ç√∫' ]
    assert_equal strings, load(strings.to_plist)
    assert_equal strings, load(strings.to_plist(:binary1))
    load(strings.to_plist).each { |s| assert_equal Encoding::UTF_8, s.encoding }
  end

  def test_load_whitespace_only_is_empty_dict
    assert_equal({}, load("  \n"))
  end

  def test_load_errors
    assert_raises(OSX::PropertyListError) { load('') }
    assert_raises(OSX::PropertyListError) { load('{a=') }
    assert_raises(OSX::PropertyListError) { load('<plist><dict><key>a</key></dict></plist>') }
    assert_raises(OSX::PropertyListError) { load('<plist><string>unterminated</plist>') }
    assert_raises(OSX::PropertyListError) { load('<plist><integer>abc</integer></plist>') }
    assert_raises(OSX::PropertyListError) { load(plutil("binary1", "<plist><string>hello world</string></plist>")[0...-10]) } # truncated
    assert_raises(TypeError) { load(nil) }
    assert_raises(TypeError) { load(42) }
    assert_operator OSX::PropertyListError, :<, StandardError
  end

  def test_load_date_forms
    assert_equal Time.gm(2005, 4, 28, 6, 32, 56), load('<plist><date>2005-04-28T06:32:56Z</date></plist>')
    assert_equal Time.gm(1901, 12, 13, 20, 45, 52), load('<plist><date>1901-12-13T20:45:52Z</date></plist>')
    assert_equal Time.gm(3000, 1, 1), load('<plist><date>3000-01-01T00:00:00Z</date></plist>')
  end

  # ===========
  # = Writing =
  # ===========

  def test_to_plist_round_trip
    assert_equal fixture, load(fixture.to_plist)
    assert_equal fixture, load(fixture.to_plist(:xml1))
    assert_equal fixture, load(fixture.to_plist('xml1'))
    assert_equal fixture, load(fixture.to_plist(:binary1))
    assert_equal complex, load(complex.to_plist) # -0.0 is written as 0.0, but -0.0 == 0.0
    assert_equal complex, load(complex.to_plist(:binary1))
  end

  def test_to_plist_scalars
    [ 'foo', '', 42, -7, 2.5, true, false, Time.gm(2010, 10, 10, 10, 10, 10) ].each do |value|
      assert_equal value, load(value.to_plist), "round trip of #{value.inspect}"
      assert_equal value, load(value.to_plist(:binary1)), "binary round trip of #{value.inspect}"
    end
  end

  def test_to_plist_matches_corefoundation
    [ fixture, complex, [], {}, 'string', 3.0 ].each do |obj|
      xml = obj.to_plist
      assert_equal plutil('xml1', xml).force_encoding(Encoding::UTF_8), xml, "#{obj.inspect[0, 60]} differs from CoreFoundation’s rendering"
    end
  end

  def test_to_plist_xml_format
    xml = { 'b' => 1, 'a' => 'x' }.to_plist
    assert_equal [
      %{<?xml version="1.0" encoding="UTF-8"?>},
      %{<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">},
      %{<plist version="1.0">},
      %{<dict>},
      %{\t<key>a</key>},
      %{\t<string>x</string>},
      %{\t<key>b</key>},
      %{\t<integer>1</integer>},
      %{</dict>},
      %{</plist>},
    ].join("\n") + "\n", xml
    assert_equal Encoding::UTF_8, xml.encoding
    refute xml.blob?
  end

  def test_to_plist_binary_format
    bin = fixture.to_plist(:binary1)
    assert bin.start_with?('bplist00')
    refute bin.blob?
    assert_equal fixture, load(plutil('xml1', bin))
  end

  def test_to_plist_symbols_and_local_times
    assert_equal({ 'key' => 'value' }, load({ key: :value }.to_plist))
    local = Time.new(2020, 6, 1, 12, 0, 0, '+02:00')
    assert_equal Time.gm(2020, 6, 1, 10), load(local.to_plist)
  end

  def test_to_plist_string_encodings
    assert_equal 'café', load('café'.encode('ISO-8859-1').to_plist)
    assert_equal 'café', load("caf\xC3\xA9".b.to_plist)
    assert_equal 'café', load("caf\x8E".b.to_plist) # invalid UTF-8 is read as MacRoman, like the extension
  end

  def test_to_plist_errors
    assert_raises(OSX::PropertyListError) { 'foo'.to_plist(:openstep) }
    assert_raises(ArgumentError) { 'foo'.to_plist(:json) }
    assert_raises(ArgumentError) { nil.to_plist }
    assert_raises(ArgumentError) { [ 1, nil ].to_plist }
    assert_raises(ArgumentError) { { 'a' => Object.new }.to_plist }
    assert_raises(OSX::PropertyListError) { { 1 => 'a' }.to_plist }
    assert_raises(RangeError) { (2**64).to_plist }
  end

  def test_dump
    io = StringIO.new(+'')
    OSX::PropertyList.dump(io, fixture)
    assert_equal fixture, load(io.string)
    io = StringIO.new(+''.b)
    OSX::PropertyList.dump(io, fixture, :binary1)
    assert io.string.start_with?('bplist00')
    assert_raises(ArgumentError) { OSX::PropertyList.dump('not an io', fixture) }
    assert_raises(ArgumentError) { OSX::PropertyList.dump(StringIO.new, fixture, :bogus) }
  end

  def test_blob
    str = +'abc'
    refute str.blob?
    str.blob = true
    assert str.blob?
    assert_includes str.to_plist, '<data>'
    str.blob = false
    assert_includes str.to_plist, '<string>abc</string>'
    assert_raises(ArgumentError) { str.blob = nil }
    assert_raises(ArgumentError) { str.blob = 1 }
    refute 'frozen'.freeze.blob?
  end

  def test_epoch
    assert_equal Time.gm(2001), OSX::PropertyList::EPOCH
  end

  # ==================
  # = Loading/compat =
  # ==================

  def test_loads_without_warnings_alongside_plist_gem
    %w[ lib/osx/plist private/plist ].permutation.each do |libs|
      code = libs.map { |l| "require #{File.join(BundleSupportTest::SUPPORT, l).dump};" }.join
      code << 'print({ "a" => [ 1 ] }.to_plist == Plist::Emit.dump({ "a" => [ 1 ] }) ? "gem" : "osx");'
      code << 'print OSX::PropertyList.load("{ a = b; }")["a"]'
      out, err, status = BundleSupportTest.ruby(code)
      assert status.success?, err
      assert_empty err
      # The gem’s to_plist wins for Hash/Array (Plist::Emit is mixed into them),
      # just like it did with the C extension.
      assert_equal 'gemb', out
    end
  end

  def test_deprecated_top_level_module
    out, err, status = BundleSupportTest.ruby(<<~RUBY)
      require #{BundleSupportTest.lib('osx/plist').dump}
      p PropertyList.load('{foo = bar; }')
      p PropertyList.load('foo', true)
    RUBY
    assert status.success?, err
    assert_equal %{{"foo" => "bar"}\n["foo", :openstep]\n}, out
    assert_equal "Warning: PropertyList is deprecated. Use OSX::PropertyList instead.\n", err
  end

  def test_large_xml_is_fast
    big = { 'items' => (1..5000).map { |i| { 'name' => "item #{i}", 'index' => i, 'tags' => %w[ a b c ] } } }
    xml = big.to_plist
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_equal big, load(xml)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - start, :<, 2.0
  end
end
