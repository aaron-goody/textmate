require "rexml/document"
require 'time'

module Subversion

  class Info
    attr_reader :entries

    def initialize(entries = [])
      @entries = entries
    end

    class XmlParser
      def initialize(xml)
        @entries = []
        REXML::Document.parse_stream(xml, self)
      end

      def xmldecl(*ignored)
      end

      def tag_start(name, attributes)
        @text = "" # an empty element (e.g. <msg></msg>) gets no text event
        case name
        when 'entry'
          @entry = Entry.new
          @entry.kind = attributes['kind']
          @entry.path = attributes['path']
          @entry.revision = attributes['revision']
        when 'repository'
          @repository = Entry::Repository.new
        when 'wc-info'
          @wc_info = Entry::WorkingCopyInfo.new
        when 'commit'
          @commit = Entry::Commit.new
          @commit.revision = attributes['revision']
        when 'conflict'
          @conflict = Entry::Conflict.new
          @conflict.type = attributes['type']
          @conflict.operation = attributes['operation']
        end
      end

      def tag_end(name)
        case name
        when 'url'
          @entry.url = @text
        when 'root'
          @repository.root = @text
        when 'uuid'
          @repository.uuid = @text
        when 'repository'
          @entry.repository = @repository
        when 'schedule'
          @wc_info.schedule = @text
        when 'text-updated'
          @wc_info.text_updated = Time.xmlschema(@text)
        when 'checksum'
          @wc_info.checksum = @text
        when 'wc-info'
          @entry.wc_info = @wc_info
        when'author'
          @commit.author = @text
        when 'date'
          @commit.date = Time.xmlschema(@text)
        when 'commit'
          @entry.commit = @commit
        when 'prev-base-file', 'prev-wc-file', 'cur-base-file'
          @conflict.send("#{name.tr('-', '_')}=", @text) if @conflict
        when 'conflict'
          (@entry.conflicts ||= []) << @conflict
          @conflict = nil
        when 'entry'
          @entries << @entry
        end
      end

      def text(text)
        @text = "#{@text}#{text}" # (new string: earlier values are stored)
      end

      def info
        Subversion::Info.new(@entries)
      end
    end


    class Entry
      attr_accessor :path, :kind, :revision, :url, :repository, :wc_info, :commit, :conflicts

      # The text conflict, if any (there are also tree and property conflicts).
      def text_conflict
        (conflicts || []).find { |conflict| conflict.type == 'text' }
      end

      class WorkingCopyInfo
        attr_accessor :schedule, :copy_from_url, :copy_from_rev, :text_updated, :prop_updated, :checksum
      end

      # The files svn leaves next to a file with a text conflict: the base
      # before (prev_base_file) and after (cur_base_file) the incoming change,
      # and the local version (prev_wc_file).
      class Conflict
        attr_accessor :type, :operation, :prev_base_file, :prev_wc_file, :cur_base_file
      end

      class Repository
        attr_accessor :root, :uuid
      end

      class Commit
        attr_accessor :revision, :author, :date
      end
    end

  end
end

if __FILE__ == $0
  p Subversion::Info::XmlParser.new(STDIN.read).info
end