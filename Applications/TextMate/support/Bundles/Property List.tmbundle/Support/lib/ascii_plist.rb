# frozen_string_literal: true
#
# Writes property lists in the old-style (NeXTSTEP/OpenStep) ASCII format,
# formatted like TextMate’s plist::to_s (Frameworks/plist/src/to_s.cc), which
# the pretty_plist binary this replaces used:
#
#   - tabs for indentation; dictionaries with at most one entry and arrays of
#     scalars stay on one line (arrays wrap after 80 bytes);
#   - keys are quoted only when needed, string values are always quoted;
#   - multi-line dictionaries are sorted by key (numeric keys numerically);
#   - <data> is written as <DEADBEEF 0102…>, booleans as :true/:false and
#     dates as @2010-05-10 20:34:12 +0000 (TextMate’s extensions).
#
# Differences from to_s.cc, so the output parses with CoreFoundation/plutil:
# non-printable characters are written as \UXXXX (not \xXX), empty keys are
# quoted, and reals are not truncated to integers.

module AsciiPlist
  module_function

  def generate (obj)
    pretty(obj, 0, false, false) + "\n"
  end

  def pretty (obj, indent, single_line, is_key)
    case obj
    when Hash          then pretty_dict(obj, indent, single_line, is_key)
    when Array         then pretty_array(obj, indent, single_line)
    when String        then obj.respond_to?(:blob?) && obj.blob? ? pretty_data(obj) : pretty_string(obj)
    when Symbol        then pretty_string(obj.to_s)
    when true          then ':true'
    when false         then ':false'
    when Integer       then obj.to_s
    when Float         then obj.finite? && obj == obj.round ? obj.round.to_s : obj.to_s
    when Time          then '@' + obj.getlocal.strftime('%F %T %z')
    else raise ArgumentError, "Cannot write #{obj.class} to a property list"
    end
  end

  def pretty_array (array, indent, single_line)
    tabs = "\t" * indent
    if array.empty?
      '( )'
    elsif single_line || fits_single_line?(array)
      res, wrap = +'', 0
      array.each do |item|
        res << ', ' unless res.empty?
        if !single_line && res.bytesize - wrap > 80
          res[-1] = "\n"
          res << tabs << "\t"
          wrap = res.bytesize
        end
        res << pretty(item, 0, true, false)
      end
      res = " #{res} "
      res[-1] = "\n" + tabs if !single_line && res.include?("\n")
      "(#{res})"
    else
      items = array.map { |item| "#{tabs}\t#{pretty(item, indent + 1, false, false)}," }
      "(\n#{items.join("\n")}\n#{tabs})"
    end
  end

  def pretty_dict (dict, indent, single_line, is_key)
    tabs = "\t" * indent
    if dict.empty?
      '{ }'
    elsif single_line || fits_single_line?(dict)
      res = +(single_line || indent == 0 || is_key ? ' ' : "\t")
      dict.sort_by { |key, _| key.b }.each do |key, value|
        res << "#{pretty_key(key)} = #{pretty(value, 0, true, false)}; "
      end
      "{#{res}}"
    else
      lines = dict.sort { |a, b| compare_keys(a[0], b[0]) }.map do |key, value|
        "\t#{pretty_key(key)} = #{pretty(value, indent + 1, false, true)};\n"
      end
      "{#{is_key ? "\n" + tabs : ''}#{lines.join(tabs)}#{tabs}}"
    end
  end

  def composite? (obj)
    obj.is_a?(Hash) || obj.is_a?(Array)
  end

  def fits_single_line? (obj)
    case obj
    when Array then obj.all? { |item| fits_single_line?(item) } && (obj.size <= 1 || obj.none? { |item| composite?(item) })
    when Hash  then obj.size <= 1 && obj.each_value.all? { |value| fits_single_line?(value) }
    else true
    end
  end

  def numeric_key? (key)
    key.match?(/\A[0-9]+\z/)
  end

  def compare_keys (lhs, rhs)
    if numeric_key?(lhs) && numeric_key?(rhs)
      lhs.to_i <=> rhs.to_i
    else
      lhs.b <=> rhs.b
    end
  end

  def pretty_key (key)
    key = key.to_s
    return key if numeric_key?(key) || key.match?(/\A[A-Za-z_][A-Za-z_.\-]*\z/)
    pretty_string(key)
  end

  ESCAPES = { "\0" => '\000', "\t" => '\t', "\n" => '\n', "\f" => '\f', "\r" => '\r', "\e" => '\033', '\\' => '\\\\', '"' => '\"' }.freeze

  def pretty_string (str)
    str = utf8(str)
    escaped = str.gsub(/[\0\t\n\f\r\e\\"]|[^\x20-\x7E\u00A0-\uD7FF\uF900-\uFFFD\u{10000}-\u{EFFFF}]|[\p{Cc}\p{Cf}\p{Cn}]/) do |ch|
      ESCAPES[ch] || (ch.ord <= 0xFFFF ? format('\U%04X', ch.ord) : ch)
    end
    %("#{escaped}")
  end

  def pretty_data (str)
    '<' + str.unpack1('H*').upcase.scan(/.{1,8}/).join(' ') + '>'
  end

  def utf8 (str)
    return str if str.encoding == Encoding::UTF_8 && str.valid_encoding?
    res = str.dup.force_encoding(Encoding::UTF_8)
    res.valid_encoding? ? res : res.scrub
  end
end
