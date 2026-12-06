require_relative 'helper'
require 'stringio'

# For every shipped bundle: all Ruby (Support scripts and inline command
# scripts) must compile on the running Ruby without warnings, must not use
# APIs removed from Ruby, and must not use the ruby18/ruby20 shims.
class TestBundleRubySources < Minitest::Test
  BundlesTest::BUNDLES.each do |bundle|
    sources = BundlesTest.ruby_sources(bundle)
    next if sources.empty?
    id = BundlesTest.name(bundle).gsub(/\W+/, '_')
    pending = BundlesTest::PENDING.include?(BundlesTest.name(bundle))

    define_method("test_#{id}_compiles") do
      skip "not ported yet" if pending
      problems = sources.filter_map do |src|
        ok, messages = BundlesTest.compile(src.code, src.label)
        "#{src.label}:\n#{messages}" if !ok || !messages.empty?
      end
      assert_empty problems, problems.join("\n")
    end

    define_method("test_#{id}_no_removed_apis") do
      skip "not ported yet" if pending
      hits = sources.flat_map do |src|
        src.code.b.each_line.with_index(1).flat_map do |line, lineno|
          BundleSupportTest::REMOVED_APIS.filter_map { |re, what| "#{src.label}:#{lineno}: #{what}" if line.match?(Regexp.new(re.source.b, re.options)) }
        end
      end
      assert_empty hits, hits.join("\n")
    end

    define_method("test_#{id}_no_legacy_ruby") do
      skip "not ported yet" if pending
      legacy = sources.select { |src| src.shebang&.match?(BundlesTest::LEGACY_SHEBANG) }.map { |src| "#{src.label}: #{src.shebang}" }
      assert_empty legacy, "Port to tmruby (bundle code) or ${TM_RUBY:-ruby} (user code):\n" + legacy.join("\n")
    end
  end

  # Shebangs are not the only way to call the shims (e.g. `ruby18 <<-'RUBY'` in a shell
  # command): no file may mention them, except the shims themselves, vendored code and
  # grammar test files.
  def test_no_ruby18_anywhere
    shims = %w[ ruby18 ruby20 tmruby ].map { |name| File.join(BundleSupportTest::SUPPORT, 'bin', name) }
    hits = Dir.glob(File.join(BundlesTest::DIR, '*.tmbundle', '**', '*')).sort.filter_map do |path|
      next if File.directory?(path) || shims.include?(path) || path.match?(%r{/(?:vendor|Tests)/})
      next if File.basename(path).match?(/\.(?:png|gif|jpe?g|icns|tiff|gz|nib)\z/)
      path.delete_prefix(BundlesTest::DIR + '/') if File.binread(path).match?(/\bruby(?:18|20)\b/n)
    end
    assert_empty hits, hits.join("\n")
  end
end
