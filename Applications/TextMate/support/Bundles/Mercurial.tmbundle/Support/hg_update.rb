$bundle        = ENV['TM_BUNDLE_SUPPORT']
work_path      = ENV['WorkPath'] || Dir.pwd

require 'open3'
require 'cgi/escape'
require $bundle+'/hg_helper.rb'
include HGHelper

begin
   # e.g. "resolving manifests", "getting file.txt", "merging other.txt",
   # then "1 files updated, 0 files merged, 0 files removed, 0 files unresolved"
   update, status = Open3.capture2e({ 'HGPLAIN' => '1' }, ENV['TM_HG'] || 'hg', 'update', '-v', chdir: work_path)

   make_head( 'Hg Update', work_path,
              [ $bundle+'/Stylesheets/hg_style.css',
                $bundle+'/Stylesheets/hg_log_style.css'] )

   lines = update.lines.map(&:chomp).reject(&:empty?)
   summary = status.success? ? lines.pop : nil
   puts "<p><strong>" + CGI.escapeHTML( summary.to_s ) + "</strong></p>" if summary
   unless lines.empty?
      puts "<ul>"
      lines.each { |line| puts "<li>" + CGI.escapeHTML( line ) + "</li>" }
      puts "</ul>"
   end
   puts '<div class="error">hg update failed</div>' unless status.success?
ensure
   make_foot()
end
