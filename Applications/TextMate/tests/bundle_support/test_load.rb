require_relative 'helper'

# Every library in Bundle Support must load under the Ruby that runs the tests,
# without warnings. Each is loaded in its own process so failures are isolated.
class TestLoadLibraries < Minitest::Test
  LIBS = Dir.glob(File.join(BundleSupportTest::SUPPORT, 'lib', '**', '*.rb')).sort

  LIBS.each do |path|
    name = path.delete_prefix(File.join(BundleSupportTest::SUPPORT, 'lib') + '/')
    define_method("test_load_#{name.gsub(/\W/, '_')}") do
      BundleSupportTest.skip_unless_cmark(self) if name == 'markdown_to_help.rb' # a script: renders stdin with cmark-gfm
      _out, err, status = BundleSupportTest.ruby("require #{path.dump}")
      assert status.success?, "#{name} failed to load:\n#{err}"
      assert_empty err, "#{name} printed warnings:\n#{err}"
    end
  end
end
