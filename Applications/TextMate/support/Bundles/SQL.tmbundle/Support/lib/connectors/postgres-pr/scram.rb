# frozen_string_literal: true
#
# SCRAM-SHA-256 client (RFC 5802, RFC 7677) for PostgreSQL 10+; it is the
# default password_encryption since PostgreSQL 14. Written for TextMate’s copy
# of postgres-pr, under the same license (Ruby’s or BSD).
#
# Channel binding (SCRAM-SHA-256-PLUS) is not supported, so the client sends
# the gs2 header “n,,”. PostgreSQL takes the user name from the startup message
# and ignores the one in the SCRAM messages.

require 'openssl'
require 'securerandom'

module PostgresPR
  class ScramSHA256
    MECHANISM  = 'SCRAM-SHA-256'
    GS2_HEADER = 'n,,'

    # +user+ is only for the RFC test vectors: PostgreSQL wants it empty.
    def initialize (password, nonce = SecureRandom.base64(18), user: "")
      @password     = ScramSHA256.saslprep(password)
      @client_nonce = nonce
      @user         = user.gsub("=", "=3D").gsub(",", "=2C")
    end

    def client_first_message
      @client_first_bare = "n=#{@user},r=#{@client_nonce}"
      GS2_HEADER + @client_first_bare
    end

    def client_final_message (server_first)
      nonce, salt, iterations = parse(server_first).values_at('r', 's', 'i')
      unless nonce&.start_with?(@client_nonce) && nonce.size > @client_nonce.size && salt && iterations =~ /\A[1-9]\d*\z/
        raise error('invalid server-first-message')
      end

      salted_password = OpenSSL::KDF.pbkdf2_hmac(@password, salt: salt.unpack1('m'), iterations: iterations.to_i, length: 32, hash: 'SHA256')
      client_key = hmac(salted_password, 'Client Key')
      stored_key = OpenSSL::Digest::SHA256.digest(client_key)

      final_without_proof = "c=#{[ GS2_HEADER ].pack('m0')},r=#{nonce}"
      auth_message = [ @client_first_bare, server_first, final_without_proof ].join(',')
      proof = client_key.bytes.zip(hmac(stored_key, auth_message).bytes).map { |a, b| a ^ b }.pack('C*')
      @server_signature = hmac(hmac(salted_password, 'Server Key'), auth_message)

      "#{final_without_proof},p=#{[ proof ].pack('m0')}"
    end

    def verify_server_final (server_final)
      attributes = parse(server_final)
      raise error(attributes['e']) if attributes['e']
      signature = attributes['v'].to_s.unpack1('m')
      unless @server_signature && signature.bytesize == @server_signature.bytesize && OpenSSL.fixed_length_secure_compare(signature, @server_signature)
        raise error('server signature mismatch')
      end
    end

    # RFC 4013 SASLprep, as PostgreSQL applies it to passwords: map non-ASCII
    # spaces to space, drop “commonly mapped to nothing” characters, NFKC.
    # Like PostgreSQL, use the raw bytes if the password is not valid UTF-8 or
    # contains prohibited characters (bidirectional checks are left out).
    MAP_TO_SPACE   = /[   -   　]/
    MAP_TO_NOTHING = /[­͏᠆᠋-᠍​-‍⁠︀-️﻿]/
    PROHIBITED     = /[\u0000-\u001F\u007F-\u009F̀́۝܏᠎‎‏‪-‮  ⁡-⁣⁪-⁯-￹-�\u{1D173}-\u{1D17A}\u{E0001}\u{E0020}-\u{E007F}\u{F0000}-\u{FFFFD}\u{100000}-\u{10FFFD}]/

    def self.saslprep (password)
      utf8 = password.to_s.dup.force_encoding(Encoding::UTF_8)
      return utf8.b if !utf8.valid_encoding? || utf8.ascii_only?
      prepared = utf8.gsub(MAP_TO_NOTHING, '').gsub(MAP_TO_SPACE, ' ').unicode_normalize(:nfkc)
      (prepared.empty? || prepared.match?(PROHIBITED)) ? utf8.b : prepared.b
    end

    private

    def hmac (key, data)
      OpenSSL::HMAC.digest('SHA256', key, data)
    end

    def parse (message)
      message.to_s.split(',').each_with_object({}) do |attribute, hash|
        key, value = attribute.split('=', 2)
        hash[key] = value if value
      end
    end

    def error (reason)
      "SCRAM authentication failed: #{reason}"
    end
  end
end
