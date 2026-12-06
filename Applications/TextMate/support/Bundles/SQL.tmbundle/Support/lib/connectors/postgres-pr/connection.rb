# coding: ascii-8bit
# frozen_string_literal: false
#
# Author:: Michael Neumann
# Copyright:: (c) 2005 by Michael Neumann
# License:: Same as Ruby's or BSD
#

require 'postgres-pr/message'
require 'postgres-pr/version'
require 'uri'
require 'socket'
require 'postgres-pr/scram'

module PostgresPR

PROTO_VERSION = 3 << 16   #196608

class Connection

  # A block which is called with the NoticeResponse object as parameter.
  attr_accessor :notice_processor

  attr_reader :params

  # TextMate: +ssl+ is :prefer (default; TLS without certificate checks if the
  # server offers it, like libpq’s sslmode=prefer), :require or :disable.
  def initialize(database, user, password=nil, uri = nil, ssl: :prefer, ssl_context: nil)
    uri ||= DEFAULT_URI

    @params = {}
    establish_connection(uri)
    negotiate_ssl(ssl, ssl_context) unless ssl == :disable || @conn.is_a?(UNIXSocket)
  
    @conn << StartupMessage.new(PROTO_VERSION, 'user' => user, 'database' => database, 'client_encoding' => 'UTF8').dump

    scram = nil
    loop do
      msg = Message.read(@conn)

      case msg
      when AuthentificationClearTextPassword
        raise ArgumentError, "no password specified" if password.nil?
        @conn << PasswordMessage.new(password).dump

      when AuthentificationCryptPassword
        raise ArgumentError, "no password specified" if password.nil?
        @conn << PasswordMessage.new(password.crypt(msg.salt)).dump

      when AuthentificationMD5Password
        raise ArgumentError, "no password specified" if password.nil?
        require 'digest/md5'

        m = Digest::MD5.hexdigest(password + user) 
        m = Digest::MD5.hexdigest(m + msg.salt)
        m = 'md5' + m
        @conn << PasswordMessage.new(m).dump

      when AuthentificationSASL
        raise ArgumentError, "no password specified" if password.nil?
        unless msg.mechanisms.include?(ScramSHA256::MECHANISM)
          raise "unsupported SASL authentication mechanisms: #{msg.mechanisms.join(', ')}"
        end
        scram = ScramSHA256.new(password)
        @conn << SASLInitialResponse.new(ScramSHA256::MECHANISM, scram.client_first_message).dump

      when AuthentificationSASLContinue
        raise "unexpected SASL message" unless scram
        @conn << SASLResponse.new(scram.client_final_message(msg.data)).dump

      when AuthentificationSASLFinal
        raise "unexpected SASL message" unless scram
        scram.verify_server_final(msg.data)
        scram = nil

      when AuthentificationKerberosV4, AuthentificationKerberosV5, AuthentificationSCMCredential, UnknownAuthType
        raise "unsupported authentication type #{msg.auth_type}"

      when AuthentificationOk
        raise "SCRAM authentication failed: no server signature" if scram
      when ErrorResponse
        raise PostgresPR.error_message(msg)
      when NoticeResponse
        @notice_processor.call(msg) if @notice_processor
      when ParameterStatus
        @params[msg.key] = msg.value
      when BackendKeyData
        # TODO
        #p msg
      when ReadyForQuery
        # TODO: use transaction status
        break
      else
        raise "unhandled message type"
      end
    end
  end

  def close
    raise "connection already closed" if @conn.nil?
    @conn << Terminate.new.dump rescue nil
    @conn.close
    @conn = nil
  end

  class Result 
    attr_accessor :rows, :fields, :cmd_tag
    def initialize(rows=[], fields=[])
      @rows, @fields = rows, fields
    end
  end

  def query(sql)
    @conn << Query.dump(sql)

    result = Result.new
    errors = []

    loop do
      msg = Message.read(@conn)
      case msg
      when DataRow
        result.rows << msg.columns.map { |col| col && col.force_encoding('UTF-8') }
      when CommandComplete
        result.cmd_tag = msg.cmd_tag
      when ReadyForQuery
        break
      when RowDescription
        result.fields = msg.fields.each { |field| field.name.force_encoding('UTF-8') }
      when CopyInResponse
      when CopyOutResponse
      when EmptyQueryResponse
      when ErrorResponse
        # TODO
        errors << msg
      when NoticeResponse
        @notice_processor.call(msg) if @notice_processor
      else
        # TODO
      end
    end

    raise errors.map { |e| PostgresPR.error_message(e) }.join("\n") unless errors.empty?

    result
  end

  DEFAULT_PORT = 5432
  DEFAULT_HOST = 'localhost'
  DEFAULT_PATH = '/tmp' 
  DEFAULT_URI = 
    if RUBY_PLATFORM.include?('win')
      'tcp://' + DEFAULT_HOST + ':' + DEFAULT_PORT.to_s 
    else
      'unix:' + File.join(DEFAULT_PATH, '.s.PGSQL.' + DEFAULT_PORT.to_s)  
    end

  # TextMate: escape +str+ for use inside '…', which only treat backslashes
  # specially when standard_conforming_strings is off (the default before 9.1).
  def escape_string(str)
    str = str.gsub("'", "''")
    str = str.gsub('\\') { '\\\\' } unless @params["standard_conforming_strings"] == "on"
    str
  end

  private

  SSL_REQUEST_CODE = 80877103

  def negotiate_ssl(mode, context)
    @conn << SSLRequest.new(SSL_REQUEST_CODE).dump
    case answer = @conn.read(1)
    when "S"
      require "openssl"
      unless context
        context = OpenSSL::SSL::SSLContext.new
        context.verify_mode = OpenSSL::SSL::VERIFY_NONE
      end
      ssl = OpenSSL::SSL::SSLSocket.new(@conn, context)
      ssl.sync_close = true
      ssl.connect
      @conn = ssl
    when "N"
      raise "server does not support SSL, but SSL was required" if mode == :require
    else
      raise "unexpected answer to SSLRequest: #{answer.inspect}"
    end
  end

  # tcp://localhost:5432
  # unix:/tmp/.s.PGSQL.5432
  def establish_connection(uri)
    u = URI.parse(uri)
    case u.scheme
    when 'tcp'
      @conn = TCPSocket.new(u.host || DEFAULT_HOST, u.port || DEFAULT_PORT)
    when 'unix'
      @conn = UNIXSocket.new(u.path)
    else
      raise 'unrecognized uri scheme format (must be tcp or unix)'
    end
  end
end

# TextMate: the message (“M”) field of an ErrorResponse, with the severity.
def self.error_message(msg)
  fields = [ msg.field_type.chr + msg.field_values.first.to_s, *msg.field_values.drop(1) ]
  fields = fields.to_h { |field| [ field[0], field[1..].force_encoding("UTF-8") ] }
  [ fields["S"], fields["M"] || msg.field_values.join(" ") ].compact.join(":  ")
end

end # module PostgresPR
