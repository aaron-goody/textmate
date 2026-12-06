#!/usr/bin/env tmruby -w

$LOAD_PATH << ENV['TM_SUPPORT_PATH'] + "/lib"
require 'open3'

module Mercurial
   def Mercurial.diff_active_file( revision, command )
      hg             = ENV['TM_HG'] || 'hg'
      target_path    = ENV['TM_SELECTED_FILE'] || ENV['TM_FILEPATH']
      work_path      = ENV['WorkPath']
      difftool        = ENV['TM_HG_EXT_DIFF']
      
      the_diff, = Open3.capture2({ "HGPLAIN" => "1" }, hg, "diff", *revision.split, "--", target_path, chdir: work_path || Dir.pwd)
      
      if the_diff.empty?
         puts "No differences found."
         exit 206
      else
         system(hg, difftool, *revision.split, "--", target_path, chdir: work_path || Dir.pwd, out: File::NULL, err: File::NULL)
         exit 206
      end
   end
end
