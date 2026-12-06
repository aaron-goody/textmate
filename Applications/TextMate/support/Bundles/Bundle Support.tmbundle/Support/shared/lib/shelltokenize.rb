require "#{ENV['TM_SUPPORT_PATH']}/private/track_usage.rb"
#
# String helpers for build command tokenization.
#
class String

	# Return a list of tokens. Tokens are separated by whitespace; single
	# quotes, double quotes and backslash escapes protect whitespace.
	def tokenize
		out_tokens = Array.new
		out_token  = +""
		state      = :normal

		self.each_char do |char|
			case state
				when :singlequote
					char == '\'' ? state = :normal : out_token << char
				when :doublequote
					char == '"' ? state = :normal : out_token << char
				when :ignore_next
					out_token << char
					state = :normal
				when :normal
					case char
						when '\\' then state = :ignore_next
						when '\''  then state = :singlequote
						when '"'   then state = :doublequote
						when /\s/  then out_tokens << out_token; out_token = +""
						else out_token << char
					end
			end
		end
		out_tokens << out_token

		out_tokens.reject {|token| token.empty? }
	end

	# insert escape sequences where needed: every ASCII character except
	# word characters, - + = / and DEL is backslash-escaped; non-ASCII
	# characters are left alone.
	def quote_filename_for_shell
		self.gsub(/[[:ascii:]&&[^-\w+=\/\x7F]]/) { |char| "\\#{char}" }
	end

end

class Array
	def quote_for_shell_arguments
		self.collect{|path| path.quote_filename_for_shell}.join(" ")
	end
end

module TextMate
	
	# parse TM environment variables
	def TextMate.selected_paths_array
		paths = nil
		paths = ENV['TM_SELECTED_FILES'].dup.tokenize if ENV.has_key?('TM_SELECTED_FILES')

		if ENV.has_key?('TM_FILEPATH') and paths.nil?
			paths = [ENV['TM_FILEPATH']]
#			if paths.nil?
#				paths = [ENV['TM_FILEPATH']]
#			else 
#				paths.push ENV['TM_FILEPATH']
#			end
		end

		if paths.nil?
			paths = [ ]
		end

		paths
	end

	def TextMate.selected_paths_for_shell
		selected_paths_array.quote_for_shell_arguments
	end

end
