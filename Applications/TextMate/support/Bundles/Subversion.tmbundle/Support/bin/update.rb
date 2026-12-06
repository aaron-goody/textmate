require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"
require "#{ENV['TM_SUPPORT_PATH']}/lib/exit_codes"
require "#{ENV['TM_SUPPORT_PATH']}/lib/textmate"
require "#{ENV['TM_BUNDLE_SUPPORT']}/lib/subversion"
require "#{ENV['TM_BUNDLE_SUPPORT']}/lib/view/update_result_html"

base = ENV['TM_PROJECT_DIRECTORY'] || ENV['TM_DIRECTORY'] || Dir.pwd
ARGV.delete_if { |f| f == base }

result = Subversion.update(base, ARGV)
if result.changes? # (also without “Updated to”, e.g. a tree conflict at the same revision)
  view = Subversion::UpdateResult::HTMLView.new(result)
  view.render
  TextMate.exit_show_html
elsif result.updates?
  TextMate::UI.tool_tip("<strong>Updated to r#{result.revision}</strong><p>No files changed.</p>", :format => :html)
else
  msg = (ARGV.empty?) ? "You are up to date." : "The selected files are up to date."
  TextMate::UI.tool_tip("<strong>Already at r#{result.revision}</strong><p>#{htmlize msg}</p>", :format => :html)
end