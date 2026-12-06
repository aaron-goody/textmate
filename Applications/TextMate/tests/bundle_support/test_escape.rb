require_relative 'helper'
require BundleSupportTest.lib('escape')

class TestEscape < Minitest::Test
  def test_e_sh_ascii
    assert_equal "a\\ b\\'c\\\"d\\$e", e_sh(%q{a b'c"d$e})
    assert_equal "''", e_sh('')
    assert_equal "a'\n'b", e_sh("a\nb")
  end

  def test_e_sh_leaves_non_ascii_alone
    assert_equal "/tmp/ü\\ x/日本", e_sh("/tmp/ü x/日本")
    assert_equal Encoding::UTF_8, e_sh("ü").encoding
  end

  def test_e_sh_invalid_utf8
    assert_equal "caf\xE9\\ x".b, e_sh("caf\xE9 x").b
  end

  def test_e_sh_round_trips_through_shell
    [ "plain", "with space", %q{q'u"o`t$e\\s}, "ü x 日本", "a\nb", "*?[]{}~#;&|<>()!" ].each do |str|
      out = IO.popen([ '/bin/sh', '-c', "printf %s #{e_sh(str)}" ], &:read)
      assert_equal str, out.force_encoding('UTF-8')
    end
  end

  def test_e_url
    assert_equal '/tmp/a_b-c.d', e_url('/tmp/a_b-c.d')
    assert_equal '/tmp/%C3%BC%20x', e_url('/tmp/ü x')
    assert_equal '%25%3F%26', e_url('%?&')
  end
end
