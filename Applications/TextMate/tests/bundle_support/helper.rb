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
