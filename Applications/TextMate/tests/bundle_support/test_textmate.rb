require_relative 'helper'
require BundleSupportTest.lib('textmate.rb')

# Moved from Support/shared/lib/selected_files_tests.rb
class TestSelectedFiles < Minitest::Test
  def test_empty
    assert_nil TextMate.selected_files(nil)
    assert_nil TextMate.selected_files('')
  end

  def test_single_file
    assert_equal [ "test'me" ], TextMate.selected_files(%q{'test'\''me'})
    assert_equal [ "test'me'again'and  ''again  '  and again." ],
      TextMate.selected_files(%q{'test'\''me'\''again'\''and  '\'\''again  '\''  and again.'})
  end

  def test_multiple_files
    assert_equal [ "test'me", "  and me", "/and  /  also ' mmh me/.rb" ],
      TextMate.selected_files(%q{'test'\''me' '  and me' '/and  /  also '\'' mmh me/.rb'})
  end

  def test_unicode
    assert_equal [ '/tmp/ünïcødé file.txt' ], TextMate.selected_files(%q{'/tmp/ünïcødé file.txt'})
  end
end
