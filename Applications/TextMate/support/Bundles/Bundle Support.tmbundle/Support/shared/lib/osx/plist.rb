# frozen_string_literal: true
#
# OSX::PropertyList — read and write property lists.
#
# Pure Ruby replacement for the plist.bundle C extension (Kevin Ballard’s
# “plist” extension, 2005, built on CoreFoundation) that Bundle Support used
# to ship. The API is the same:
#
#   OSX::PropertyList.load(io_or_string)        -> object
#   OSX::PropertyList.load(io_or_string, true)  -> [object, format]
#   OSX::PropertyList.dump(io, obj, format = :xml1)
#   Object#to_plist(format = :xml1)             -> String
#   String#blob? / String#blob=                 (<data> ⇔ String)
#
# Formats are :xml1, :binary1 and :openstep. All three can be read; :xml1
# and :binary1 can be written (CoreFoundation never supported writing
# OpenStep, so :openstep raises OSX::PropertyListError like it always did).
#
# Mapping (same as the C extension):
#   <dict> ⇔ Hash, <array> ⇔ Array, <string> ⇔ String, <integer> ⇔ Integer,
#   <real> ⇔ Float, <true/>/<false/> ⇔ true/false, <date> ⇔ Time (UTC),
#   <data> ⇔ String with blob? == true (binary encoding).
# Additionally, Symbols are written as strings (the extension raised).
#
# XML, the format used by tm_dialog and most callers, is parsed in Ruby.
# Binary and old-style (NeXTSTEP/OpenStep, e.g. “{ key = value; }”) plists
# are converted to XML by /usr/bin/plutil first, as is writing :binary1.

module OSX
  class PropertyListError < StandardError; end

  module PropertyList
    EPOCH  = Time.gm(2001).freeze
    PLUTIL = '/usr/bin/plutil'

    XML_HEADER = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
    XML

    UNCONVERTIBLE = 'An object in the argument tree could not be converted'
    FORMATS       = %i[ xml1 binary1 openstep ].freeze

    module_function

    # Loads a property list from an IO (anything responding to +read+) or a
    # String. With +format+ true, returns [object, format_symbol].
    def load (obj, format = false)
      data = obj.respond_to?(:read) ? obj.read : obj
      raise TypeError, "no implicit conversion of #{data.class} into String" unless data.respond_to?(:to_str)
      res, fmt = Parser.parse(data.to_str)
      format ? [ res, fmt ] : res
    end

    # Writes +obj+ as a property list to +io+ (anything responding to
    # +write+). Returns whatever io.write returns.
    def dump (io, obj, format = :xml1)
      raise ArgumentError, 'Argument 1 must be an IO object' unless io.respond_to?(:write)
      io.write(generate(obj, format, 'Argument 3'))
    end

    def generate (obj, format = :xml1, arg = 'Argument 2') # :nodoc:
      format = format.to_sym if format.respond_to?(:to_sym)
      case format
      when :xml1     then Writer.new.xml(obj)
      when :binary1  then plutil('binary1', Writer.new.xml(obj))
      when :openstep then raise PropertyListError, 'Property list format kCFPropertyListOpenStepFormat not supported for writing'
      else raise ArgumentError, "#{arg} must be one of :xml1, :binary1, or :openstep"
      end
    end

    # Converts +data+ with plutil, returns the result as a binary string.
    def plutil (format, data) # :nodoc:
      require 'open3'
      out, err, status = Open3.capture3(PLUTIL, '-convert', format, '-o', '-', '-', stdin_data: data, binmode: true)
      raise PropertyListError, err.sub(/\A<stdin>: */, '').strip unless status.success?
      out
    rescue SystemCallError => e
      raise PropertyListError, "#{PLUTIL}: #{e.message}"
    end

    # ==========
    # = Reader =
    # ==========

    module Parser # :nodoc:
      UTF8_BOM = "\xEF\xBB\xBF".b.freeze
      ENTITIES = { 'lt' => '<', 'gt' => '>', 'amp' => '&', 'quot' => '"', 'apos' => "'" }.freeze

      module_function

      def parse (str)
        bytes = str.b
        bytes = bytes.byteslice(3..) if bytes.start_with?(UTF8_BOM)
        head  = bytes.lstrip

        if head.start_with?('bplist')
          [ parse_xml(PropertyList.plutil('xml1', bytes)), :binary1 ]
        elsif head.match?(/\A<(?:\?xml|!DOCTYPE|!--|plist[\s>\/])/)
          begin
            [ parse_xml(bytes), :xml1 ]
          rescue PropertyListError
            # Let CoreFoundation judge anything we could not parse
            # (other encodings, unusual markup) and report errors.
            [ parse_xml(PropertyList.plutil('xml1', bytes)), :xml1 ]
          end
        elsif bytes.start_with?("\xFE\xFF".b, "\xFF\xFE".b)
          [ parse_xml(PropertyList.plutil('xml1', bytes)), :xml1 ] # UTF-16
        else
          raise PropertyListError, 'Unexpected EOF' if bytes.empty?
          [ parse_xml(PropertyList.plutil('xml1', bytes)), :openstep ]
        end
      end

      def parse_xml (bytes)
        require 'strscan'
        bytes = bytes.b
        str   = bytes.dup.force_encoding(Encoding::UTF_8)
        encoding = bytes[/\A\s*<\?xml[^>]*?encoding\s*=\s*["']([^"']+)["']/n, 1]
        str = transcode(bytes, encoding) if encoding && !encoding.match?(/\Autf-?8\z/i)
        error('invalid UTF-8') unless str.valid_encoding?

        s = StringScanner.new(str)
        skip_misc(s)
        if s.scan(/<plist\b[^>]*>/)
          res = value(s)
          skip_misc(s)
          s.scan(%r{</plist\s*>}) or error('expected </plist>', s)
        else
          res = value(s)
        end
        skip_misc(s)
        error('junk after property list', s) unless s.eos?
        res
      end

      def transcode (bytes, encoding)
        bytes.dup.force_encoding(encoding).encode(Encoding::UTF_8)
      rescue ArgumentError, EncodingError
        error("unsupported encoding #{encoding}")
      end

      def skip_misc (s)
        nil while s.skip(/\s+|<\?.*?\?>|<!--.*?-->|<!DOCTYPE(?:[^>\[]|\[[^\]]*\])*>/m)
      end

      def value (s)
        skip_misc(s)
        tag = s.scan(/<([A-Za-z]+)\s*(\/)?>/) ? s[1] : error('expected a value', s)
        empty = s[2]

        case tag
        when 'dict'
          hash = {}
          return hash if empty
          loop do
            skip_misc(s)
            break if s.skip(%r{</dict\s*>})
            if s.skip(%r{<key\s*/>})
              key = +''
            elsif s.skip(/<key\s*>/)
              key = text(s, 'key')
            else
              error('expected <key>', s)
            end
            hash[key] = value(s)
          end
          hash
        when 'array'
          array = []
          return array if empty
          loop do
            skip_misc(s)
            break if s.skip(%r{</array\s*>})
            array << value(s)
          end
          array
        when 'true', 'false'
          s.skip(%r{\s*</#{tag}\s*>}) or error("expected </#{tag}>", s) unless empty
          tag == 'true'
        else
          content = empty ? +'' : text(s, tag)
          case tag
          when 'string'  then content
          when 'integer' then integer(content)
          when 'real'    then real(content)
          when 'date'    then date(content)
          when 'data'    then data(content)
          else error("unknown tag <#{tag}>", s)
          end
        end
      end

      # Text content up to </tag>, with entities and CDATA decoded.
      def text (s, tag)
        raw = s.scan_until(%r{</#{tag}\s*>}) or error("missing </#{tag}>", s)
        raw = raw.byteslice(0, raw.bytesize - s.matched.bytesize)
        return raw unless raw.include?('<') || raw.include?('&')
        raw.gsub(/<!\[CDATA\[(.*?)\]\]>|<!--.*?-->|&(#x\h+|#\d+|[A-Za-z]+);|[<&]/m) do
          if $1
            $1
          elsif $2
            entity($2)
          elsif $& == '<' || $& == '&'
            error("unexpected #{$&} inside <#{tag}>")
          else
            '' # comment
          end
        end
      end

      def entity (name)
        case name
        when /\A#x(\h+)\z/ then [ $1.hex ].pack('U')
        when /\A#(\d+)\z/  then [ $1.to_i ].pack('U')
        else ENTITIES[name] or error("unknown entity &#{name};")
        end
      rescue RangeError
        error("invalid character reference &#{name};")
      end

      def integer (str)
        str = str.strip
        str =~ /\A[+-]?0x/i ? Integer(str.sub(/0x/i, ''), 16) : Integer(str, 10)
      rescue ArgumentError
        error("invalid integer #{str.inspect}")
      end

      def real (str)
        case str = str.strip.downcase
        when 'nan'                     then Float::NAN
        when /\A\+?inf(inity)?\z/      then Float::INFINITY
        when /\A-inf(inity)?\z/        then -Float::INFINITY
        else Float(str)
        end
      rescue ArgumentError
        error("invalid real #{str.inspect}")
      end

      def date (str)
        if str.strip =~ /\A(-?\d{4,})(?:-(\d\d)(?:-(\d\d)(?:T(\d\d)(?::(\d\d)(?::(\d\d))?)?)?)?)?Z?\z/
          Time.utc($1.to_i, ($2 || 1).to_i, ($3 || 1).to_i, $4.to_i, $5.to_i, $6.to_i)
        else
          error("invalid date #{str.inspect}")
        end
      rescue ArgumentError
        error("invalid date #{str.inspect}")
      end

      def data (str)
        res = str.unpack1('m')
        res.blob = true
        res
      end

      def error (message, scanner = nil)
        if scanner
          line = scanner.string.byteslice(0, scanner.pos).count("\n") + 1
          message = "#{message} at line #{line}"
        end
        raise PropertyListError, "XML property list parser: #{message}"
      end
    end

    # ==========
    # = Writer =
    # ==========

    # Produces the same XML as CoreFoundation (sorted keys, tab indent,
    # base64 line lengths), so output matches what plutil would write.
    class Writer # :nodoc:
      ESCAPES = { '&' => '&amp;', '<' => '&lt;', '>' => '&gt;' }.freeze
      INT64   = (-(2**63)...(2**64)).freeze

      def xml (obj)
        out = XML_HEADER.dup
        emit(obj, out, 0)
        out << "</plist>\n"
      end

      private

      def emit (obj, out, level)
        indent = "\t" * level
        case obj
        when String
          if obj.blob?
            emit_data(obj, out, level)
          else
            out << indent << '<string>' << escape(obj) << "</string>\n"
          end
        when Symbol
          out << indent << '<string>' << escape(obj.to_s) << "</string>\n"
        when Hash
          return out << indent << "<dict/>\n" if obj.empty?
          pairs = {}
          obj.each do |key, val|
            key = key.to_s if key.is_a?(Symbol)
            raise PropertyListError, "Dictionary keys must be strings (got #{key.class})" unless key.is_a?(String)
            pairs[utf8(key)] = val
          end
          out << indent << "<dict>\n"
          pairs.keys.sort.each do |key|
            out << indent << "\t<key>" << escape(key) << "</key>\n"
            emit(pairs[key], out, level + 1)
          end
          out << indent << "</dict>\n"
        when Array
          return out << indent << "<array/>\n" if obj.empty?
          out << indent << "<array>\n"
          obj.each { |val| emit(val, out, level + 1) }
          out << indent << "</array>\n"
        when Integer
          raise RangeError, "integer #{obj} too big to convert to a property list" unless INT64.cover?(obj)
          out << indent << '<integer>' << obj.to_s << "</integer>\n"
        when Float
          out << indent << '<real>' << real(obj) << "</real>\n"
        when true
          out << indent << "<true/>\n"
        when false
          out << indent << "<false/>\n"
        when Time
          out << indent << '<date>' << obj.getutc.strftime('%Y-%m-%dT%H:%M:%SZ') << "</date>\n"
        else
          if defined?(::Date) && obj.is_a?(::Date)
            emit(obj.to_time, out, level)
          else
            raise ArgumentError, UNCONVERTIBLE
          end
        end
      end

      def emit_data (str, out, level)
        tabs   = "\t" * [ level, 8 ].min
        width  = 76 - 8 * [ level, 8 ].min
        base64 = [ str ].pack('m0')
        out << "\t" * level << "<data>\n"
        0.step(base64.size - 1, width) { |i| out << tabs << base64[i, width] << "\n" }
        out << "\t" * level << "</data>\n"
      end

      def real (f)
        if f.nan?           then 'nan'
        elsif f.infinite?   then f > 0 ? '+infinity' : '-infinity'
        elsif f.zero?       then '0.0'
        else format('%.17g', f)
        end
      end

      def escape (str)
        str = utf8(str)
        str.match?(/[&<>]/) ? str.gsub(/[&<>]/, ESCAPES) : str
      end

      # Like the extension: interpret bytes as UTF-8, else as MacRoman.
      def utf8 (str)
        enc = str.encoding
        return str if enc == Encoding::UTF_8 && str.valid_encoding?
        if enc == Encoding::UTF_8 || enc == Encoding::BINARY || enc == Encoding::US_ASCII
          res = str.dup.force_encoding(Encoding::UTF_8)
          return res if res.valid_encoding?
          return str.dup.force_encoding(Encoding::MacRoman).encode(Encoding::UTF_8)
        end
        str.encode(Encoding::UTF_8)
      rescue EncodingError
        str.dup.force_encoding(Encoding::MacRoman).encode(Encoding::UTF_8)
      end
    end
  end
end

class Object
  # Returns the property list representation of the receiver as a String.
  # +format+ is :xml1 (default) or :binary1.
  #
  # Note: if the vendored plist gem (private/plist) is also loaded, it
  # mixes its own to_plist into Hash and Array, which takes precedence,
  # exactly as it did with the C extension.
  def to_plist (format = :xml1)
    OSX::PropertyList.generate(self, format)
  end
end

class String
  # Whether this string is written as <data> (and was read from <data>).
  def blob?
    @blob ? true : false
  end

  def blob= (b)
    raise ArgumentError, 'Argument 1 must be true or false' unless b == true || b == false
    @blob = b
  end
end

# Deprecated alias kept from the C extension: forwards to OSX::PropertyList
# after printing a one-time warning.
module PropertyList
  def self.method_missing (name, *args, &block)
    if OSX::PropertyList.respond_to?(name)
      unless @warned
        @warned = true
        $stderr.puts 'Warning: PropertyList is deprecated. Use OSX::PropertyList instead.'
      end
      OSX::PropertyList.send(name, *args, &block)
    else
      super
    end
  end

  def self.respond_to_missing? (name, include_private = false)
    OSX::PropertyList.respond_to?(name) || super
  end
end
