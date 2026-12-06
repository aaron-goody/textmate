require_relative 'helper'
require BundleSupportTest.lib('shelltokenize.rb')

class TestShellTokenize < Minitest::Test
  def test_tokenize_quotes_and_escapes
    assert_equal [ 'a b', 'c d', 'é f', 'g' ], %q{a\ b "c d" 'é f' g}.tokenize
  end

  def test_tokenize_last_short_token
    assert_equal [ 'abc', 'd' ], 'abc d'.tokenize
    assert_equal [ 'x' ], 'x'.tokenize
  end

  def test_tokenize_whitespace
    assert_equal [], ''.tokenize
    assert_equal [ 'a', 'b' ], "  a \t\n b  ".tokenize
  end

  def test_tokenize_selected_files_format
    files = %q{'/Users/me/My Project/ünïcødé.txt' '/tmp/it'\''s.rb'}
    assert_equal [ '/Users/me/My Project/ünïcødé.txt', "/tmp/it's.rb" ], files.tokenize
  end

  def test_tokenize_keeps_encoding
    assert_equal Encoding::UTF_8, "'é'".tokenize.first.encoding
  end

  def test_tokenize_does_not_modify_frozen_receiver
    assert_equal [ 'a' ], 'a'.freeze.tokenize
  end

  def test_quote_filename_for_shell
    assert_equal 'x\ y/ü\ \(1\)\.txt', 'x y/ü (1).txt'.quote_filename_for_shell
    assert_equal %q{it\'s\$HOME}, %q{it's$HOME}.quote_filename_for_shell
    assert_equal 'a-b+c=d/e_f', 'a-b+c=d/e_f'.quote_filename_for_shell
  end

  def test_quote_for_shell_arguments
    assert_equal 'a\ b c', [ 'a b', 'c' ].quote_for_shell_arguments
  end

  def test_selected_paths
    with_env('TM_SELECTED_FILES' => %q{'/a b' '/c'}, 'TM_FILEPATH' => '/d') do
      assert_equal [ '/a b', '/c' ], TextMate.selected_paths_array
      assert_equal '/a\ b /c', TextMate.selected_paths_for_shell
    end
    with_env('TM_SELECTED_FILES' => nil, 'TM_FILEPATH' => '/d e') do
      assert_equal [ '/d e' ], TextMate.selected_paths_array
    end
    with_env('TM_SELECTED_FILES' => nil, 'TM_FILEPATH' => nil) do
      assert_equal [], TextMate.selected_paths_array
    end
  end

  private

  def with_env (vars)
    saved = vars.keys.to_h { |key| [ key, ENV[key] ] }
    vars.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end
end
