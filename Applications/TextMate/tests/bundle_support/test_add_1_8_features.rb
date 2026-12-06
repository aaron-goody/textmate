require_relative 'helper'
require BundleSupportTest.lib('ruby1.9/add_1.8_features.rb')

# Moved from the inline tests in Support/shared/lib/ruby1.9/add_1.8_features.rb
class TestStringExtensions < Minitest::Test
  def test_basic_grep
    str = "a\nb\nc\nd"
    assert_equal [ "c\n" ], str.grep(/c/)
    assert_equal [], str.grep(/x/)
  end

  def test_multi_grep
    assert_equal [ "cat\n", "car" ], "dog\ncat\nfred\ncar".grep(/a/)
  end

  def test_basic_reject
    str = "a\nb\nc\nd"
    assert_equal [ "a\n", "b\n", "d" ], str.reject { |l| l =~ /c/ }
    assert_equal [ "a\n", "b\n", "c\n", "d" ], str.reject { |l| l =~ /x/ }
  end

  def test_multi_reject
    assert_equal [ "a\n", "d" ], "a\nb\nc\nd".reject { |l| l =~ /[bc]/ }
  end

  def test_map
    assert_equal [ "A\n", "B\n", "C" ], "a\nb\nc".map { |l| l.upcase }
  end

  def test_inject
    assert_equal 3, "a\nb\nc".inject(0) { |n, _| n + 1 }
  end
end
