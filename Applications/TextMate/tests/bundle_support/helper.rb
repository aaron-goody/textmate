# Shared setup for Bundle Support tests: point TM_* variables at the copy of
# Bundle Support that ships inside the app, like TextMate does for commands.
require 'minitest'
require 'open3'
require 'rbconfig'

module BundleSupportTest
  BUNDLE  = File.expand_path('../../support/Bundles/Bundle Support.tmbundle', __dir__)
  SUPPORT = File.join(BUNDLE, 'Support', 'shared')

  ENV['TM_BUNDLE_SUPPORT'] = File.join(BUNDLE, 'Support')
  ENV['TM_SUPPORT_PATH']   = SUPPORT

  # Methods/libraries removed from Ruby that 1.8-era code tends to use: these
  # only fail when the code path runs, so tests scan sources for them.
  REMOVED_APIS = {
    /\b(?:File|Dir|FileTest)\.exists\?/                 => 'File.exists?/Dir.exists? (removed in 3.2; use exist?)',
    /\bURI\.(?:escape|encode|unescape|decode)\b/        => 'URI.escape and friends (removed in 3.0)',
    /\b(?:Fixnum|Bignum)\b/                             => 'Fixnum/Bignum (removed in 3.2; use Integer)',
    /\.(?:taint|untaint|tainted\?|trust|untrust)\b/     => 'taint tracking (removed in 3.2)',
    /\brequire\s*\(?\s*['"](?:iconv|jcode|ftools|parsedate)['"]/ => 'Ruby 1.8 stdlib (removed)',
    /\bERB\.new\([^)]*,\s*(?:nil|\d+)\s*,/              => 'ERB.new positional safe_level/trim_mode (removed in 3.x)',
    /(?<![\w.])open\(\s*["']\|/                         => 'Kernel#open("|cmd") (removed in 4.0; use IO.popen)',
    /^\s*require\s+['"]cgi['"]/                         => "require 'cgi' (removed in 4.0; use cgi/escape)",
  }

  module_function

  def lib (name)
    File.join(SUPPORT, 'lib', name)
  end

  # Run Ruby code in a fresh interpreter with the Bundle Support environment.
  # Returns [stdout, stderr, status].
  def ruby (code, stdin: '', flags: [ '-w' ])
    Open3.capture3(ENV.to_h, RbConfig.ruby, *flags, '-e', code, stdin_data: stdin)
  end
end
