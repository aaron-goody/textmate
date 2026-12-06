# Loads the vendored plist gem (https://github.com/patsplat/plist).
# Vendored from master at e007a5765b9d3f90e81156669e1091e60c132459
# (3.7.2 + “Avoid CGI removal warning on Ruby 4.0”): lib/, LICENSE.txt,
# README.rdoc and CHANGELOG.rdoc, unmodified.
plist_lib = "#{ENV['TM_SUPPORT_PATH']}/private/vendor/plist/lib"
$LOAD_PATH << plist_lib unless $LOAD_PATH.include?(plist_lib)
require 'plist'
