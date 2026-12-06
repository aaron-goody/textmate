# Shared by test_avian.rb and test_text.rb: stubs and checks for the
# password based encrypt/decrypt commands (Bundle Support’s lib/password_crypt.rb).
require_relative 'helper'

module PasswordCryptTest
  # Stub $DIALOG: answers string requests with $STUB_STRING, or with the
  # lines of «dir»/answers (one per request, the last one repeated). Logs
  # its argv and environment to «dir»/spawned.log.
  DIALOG = <<~'SH'
    #!/bin/sh
    dir=$(dirname "$0")
    { echo "$0 $*"; env; } >> "$dir/spawned.log"
    case "$1 $2" in
      "nib --load")  printf 1 ;;
      "nib --modal")
        if [ -f "$dir/answers" ]; then
          n=$(( $(cat "$dir/count" 2>/dev/null || echo 0) + 1 )); echo $n > "$dir/count"
          STUB_STRING=$(sed -n "${n}p" "$dir/answers"); [ -n "$STUB_STRING" ] || STUB_STRING=$(tail -n 1 "$dir/answers")
        fi
        printf '<plist version="1.0"><dict><key>eventInfo</key><dict><key>returnArgument</key><string>%s</string></dict></dict></plist>' "$STUB_STRING" ;;
      *)             echo "unexpected dialog call: $*" >&2; exit 1 ;;
    esac
  SH

  # Stub openssl, first in PATH (put in «dir»/bin): logs argv and environment.
  OPENSSL = <<~'SH'
    #!/bin/sh
    { echo "$0 $*"; env; } >> "$(dirname "$0")/../spawned.log"
    echo "stub openssl must not be used" >&2
    exit 1
  SH

  # Encrypted by the old commands: `openssl enc -aes128 [-a]` (LibreSSL),
  # password “old pass”.
  LEGACY_PASSWORD   = 'old pass'
  LEGACY_MD5_BASE64 = "U2FsdGVkX1+KLignkVYymkEA06k+vxRY99hl36IjKXY=\n"   # -md md5,    “legacy ünï\n”
  LEGACY_SHA_BASE64 = "U2FsdGVkX1+PKs4aDUuUfc0XmpqN+NFqzaCfX+9l1lo=\n"   # -md sha256, “legacy sha256\n”
  LEGACY_MD5_BINARY = 'U2FsdGVkX18Cnay6LX7pRxgrhdPhbd7ezGx9T3bJrnzbYcoE7Yicye0PtYUfq89l'.unpack1('m') # -md md5, “Avian legacy ünï\n”

  OPENSSL_DECRYPT = %w[ enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 ]

  module_function

  # Paths of real openssl binaries to check interoperability with.
  def openssl_binaries
    [ '/usr/bin/openssl', '/opt/homebrew/opt/openssl/bin/openssl', '/usr/local/opt/openssl/bin/openssl' ].select { |p| File.executable?(p) }
  end

  # Decrypt with the openssl CLI, password via a pipe (-pass fd:3).
  def openssl_decrypt (openssl, data, password, base64: false)
    rd, wr = IO.pipe
    wr.write(password + "\n")
    wr.close
    args = [ openssl, *OPENSSL_DECRYPT ] + (base64 ? [ '-a' ] : []) + [ '-pass', 'fd:3' ]
    Open3.capture3(*args, stdin_data: data, binmode: true, 3 => rd)
  ensure
    rd&.close
  end

  # Every file left in dir (including the stubs’ spawned.log) except the
  # stub’s answers, with the files that contain needle.
  def files_containing (dir, needle)
    Dir.glob(File.join(dir, '**', '*'), File::FNM_DOTMATCH).select do |path|
      File.file?(path) && File.basename(path) != 'answers' && File.binread(path).include?(needle.b)
    end
  end
end
