require "#{ENV['TM_SUPPORT_PATH']}/lib/textmate"
require "#{ENV['TM_BUNDLE_SUPPORT']}/lib/subversion"
require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"

unless ARGV.empty?
  # `svn resolved` is deprecated (since 1.5) in favour of this
  TextMate::UI.tool_tip("<strong>svn resolve</strong><p>#{htmlize Subversion.run("resolve", "--accept", "working", Subversion.esc(ARGV))}</p>", :format => :html)
end
