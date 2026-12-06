# encoding: utf-8
# hg push with the default path; prints hg's output (shown as a tool tip).

require 'open3'
require ENV['TM_SUPPORT_PATH'] + '/lib/progress'

hg        = ENV['TM_HG'] || 'hg'
work_path = ENV['WorkPath'] || Dir.pwd

out = TextMate::call_with_progress(:title => "Push to default repos.", :message => "Accessing Parent Repository…") do
   Open3.capture2e({ 'HGPLAIN' => '1' }, hg, 'push', chdir: work_path, stdin_data: '').first
end
print out
