require_relative 'helper'

# Loading a file (test_load.rb) does not catch calls to methods that were
# removed from Ruby; those only fail when the code path runs. Scan the
# sources for the ones that have bitten us or are likely in 1.8-era code.
class TestRemovedRubyAPIs < Minitest::Test
  REMOVED = {
    /\b(?:File|Dir|FileTest)\.exists\?/                 => 'File.exists?/Dir.exists? (removed in 3.2; use exist?)',
    /\bURI\.(?:escape|encode|unescape|decode)\b/        => 'URI.escape and friends (removed in 3.0)',
    /\b(?:Fixnum|Bignum)\b/                             => 'Fixnum/Bignum (removed in 3.2; use Integer)',
    /\.(?:taint|untaint|tainted\?|trust|untrust)\b/     => 'taint tracking (removed in 3.2)',
    /\brequire\s*\(?\s*['"](?:iconv|jcode|ftools|parsedate)['"]/ => 'Ruby 1.8 stdlib (removed)',
    /\bERB\.new\([^)]*,\s*(?:nil|\d+)\s*,/              => 'ERB.new positional safe_level/trim_mode (removed in 3.x)',
    /(?<![\w.])open\(\s*["']\|/                         => 'Kernel#open("|cmd") (removed in 4.0; use IO.popen)',
    /^\s*require\s+['"]cgi['"]/                         => "require 'cgi' (removed in 4.0; use cgi/escape)",
  }

  SOURCES = Dir.glob(File.join(BundleSupportTest::SUPPORT, '{lib,bin,private}', '**', '*'))
    .reject { |path| path.include?('/vendor/') || File.directory?(path) }
    .select { |path| path.end_with?('.rb') || File.read(path, 64).to_s.b.match?(/\A#!.*\b(?:tm)?ruby/) }

  def test_no_removed_apis
    hits = SOURCES.flat_map do |path|
      File.foreach(path).with_index(1).flat_map do |line, lineno|
        line = line.b # some legacy files are not valid UTF-8
        REMOVED.filter_map { |re, what| "#{path.delete_prefix(BundleSupportTest::SUPPORT + '/')}:#{lineno}: #{what}" if line.match?(Regexp.new(re.source.b, re.options)) }
      end
    end
    assert_empty hits, hits.join("\n")
  end
end
