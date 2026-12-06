# frozen_string_literal: true
#
# OSX::Keychain — read and write internet passwords in the user’s keychain.
#
# Pure Ruby replacement for the keychain.bundle C extension that Bundle
# Support used to ship (Security.framework, SecKeychain*InternetPassword).
# Same API; the work is done by /usr/bin/security:
#
#   OSX::Keychain.internet_password_for(account:, server:, protocol:,
#                                       [auth:], [port:], [path:])
#     -> password String, or nil when there is no such item
#   OSX::Keychain.set_internet_password_for(account:, server:, protocol:,
#                                           password:, [auth:], [port:], [path:])
#     -> true (an existing item is updated)
#   OSX::Keychain.destroy_internet_password_for(account:, server:, protocol:, ...)
#     -> true if an item was deleted, else false
#
# protocol and auth are four-character codes (see ProtocolType and
# AuthenticationType), e.g. 'mysq', 'http', 'ftp '. Missing required keys
# raise ArgumentError ("account required"). Errors from the keychain raise
# StandardError, a denied/failed authorisation raises SecurityError.
#
# Note: set_internet_password_for passes the password to security(1) on its
# command line, so it is briefly visible to other processes of the same
# machine (e.g. via ps). security(1) offers no other non-interactive way.

module OSX
  module Keychain
    module AuthenticationType
      NTLM       = 'ntlm'
      MSN        = 'msna'
      DPA        = 'dpaa'
      RPA        = 'rpaa'
      HTTPBasic  = 'http'
      HTTPDigest = 'httd'
      HTMLForm   = 'form'
      Default    = 'dflt'
    end

    module ProtocolType
      FTP        = 'ftp '
      FTPAccount = 'ftpa'
      HTTP       = 'http'
      IRC        = 'irc '
      NNTP       = 'nntp'
      POP3       = 'pop3'
      SMTP       = 'smtp'
      SOCKS      = 'sox '
      IMAP       = 'imap'
      LDAP       = 'ldap'
      AppleTalk  = 'atlk'
      AFP        = 'afp '
      Telnet     = 'teln'
      SSH        = 'ssh '
      FTPS       = 'ftps'
      HTTPS      = 'htps'
      HTTPProxy  = 'htpx'
      HTTPSProxy = 'htsx'
      FTPProxy   = 'ftpx'
      SMB        = 'smb '
      RTSP       = 'rtsp'
      RTSPProxy  = 'rtsx'
      DAAP       = 'daap'
      EPPC       = 'eppc'
      IPP        = 'ipp '
      NNTPS      = 'ntps'
      LDAPS      = 'ldps'
      TelnetS    = 'tels'
      IMAPS      = 'imps'
      IRCS       = 'ircs'
      POP3S      = 'pops'
    end

    # Exit statuses of security(1): the low byte of the OSStatus.
    ITEM_NOT_FOUND = 44  # errSecItemNotFound  (-25300)
    AUTH_FAILED    = 51  # errSecAuthFailed    (-25293)
    USER_CANCELED  = 128 # userCanceledErr     (-128)

    @security_path = '/usr/bin/security'

    class << self
      # Path of the security(1) tool, overridable for tests.
      attr_accessor :security_path

      def internet_password_for (data)
        out, err, status = security('find-internet-password', *search_args(data), '-g')
        return nil if status.exitstatus == ITEM_NOT_FOUND
        check(status, err)
        parse_password(err) || parse_password(out) or raise StandardError, 'Unable to read password from security(1) output'
      end

      def set_internet_password_for (data)
        args = search_args(data, default_auth: AuthenticationType::Default)
        _, err, status = security('add-internet-password', *args, '-U', '-w', fetch(data, :password))
        check(status, err)
        true
      end

      def destroy_internet_password_for (data)
        _, _, status = security('delete-internet-password', *search_args(data))
        status.success?
      end

      private

      def search_args (data, default_auth: nil)
        args = [ '-a', fetch(data, :account), '-s', fetch(data, :server), '-r', four_char(fetch(data, :protocol)) ]
        if data.key?(:auth)
          args.push('-t', four_char(data[:auth].to_s))
        elsif default_auth
          args.push('-t', default_auth)
        end
        port = data.key?(:port) ? data[:port].to_i : 0
        args.push('-P', port.to_s) unless port.zero?
        path = data.key?(:path) ? data[:path].to_s : ''
        args.push('-p', path) unless path.empty?
        args
      end

      def fetch (data, key)
        raise ArgumentError, "#{key} required" unless data.key?(key)
        data.fetch(key).to_s
      end

      # FourCharCodes are exactly four bytes (e.g. 'ftp ').
      def four_char (code)
        code.b.ljust(4, ' ')[0, 4]
      end

      def security (*args)
        require 'open3'
        Open3.capture3(security_path, *args, binmode: true)
      rescue SystemCallError => e
        raise StandardError, "#{security_path}: #{e.message}"
      end

      def check (status, err)
        return if status.success?
        message = err.to_s.force_encoding(Encoding::UTF_8).scrub.lines.last.to_s.sub(/\Asecurity: (\w+: )?/, '').strip
        message = "security exited with status #{status.exitstatus}" if message.empty?
        raise SecurityError, message if [ AUTH_FAILED, USER_CANCELED ].include?(status.exitstatus)
        raise StandardError, message
      end

      # `security … -g` prints the password to stderr as one of:
      #   password: "secret"
      #   password: 0x736563726574  "secret"   (non-printable/non-ASCII)
      #   password:                             (empty password)
      def parse_password (text)
        text.to_s.b.each_line do |line|
          case line.chomp
          when /\Apassword: 0x(\h*)/   then return utf8([ $1 ].pack('H*'))
          when /\Apassword: "(.*)"\z/m then return utf8($1)
          when /\Apassword:\s*\z/      then return +''
          end
        end
        nil
      end

      def utf8 (str)
        res = str.dup.force_encoding(Encoding::UTF_8)
        res.valid_encoding? ? res : str
      end
    end
  end
end
