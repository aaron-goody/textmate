# encoding: utf-8
#
# Password-based AES encryption in the format of `openssl enc`, done with
# Ruby’s OpenSSL library so the password never reaches a command line, the
# environment or a temporary file.
#
# Encrypted data is “Salted__”, an 8 byte salt and AES-256-CBC ciphertext,
# with key and IV derived by PBKDF2-HMAC-SHA256 (600 000 iterations). It can
# be decrypted outside TextMate with OpenSSL or macOS’s LibreSSL:
#
#   openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 [-a] -in «file»
#
# (-a for the base64 text of the Text bundle’s command, not for Avian’s
# binary *.crypt files.)
#
# Decryption also accepts data written by the old commands, which ran
# `openssl enc -aes128` without -pbkdf2 (AES-128-CBC, key from the weak
# EVP_BytesToKey with MD5, or SHA-256 with OpenSSL 1.1 and later).
#
# Avian.tmbundle and Text.tmbundle ship identical copies of this file.

require 'openssl'

module PasswordCrypt
  class Error < StandardError; end
  class WrongPassword < Error; end

  MAGIC      = 'Salted__'.b
  CIPHER     = 'aes-256-cbc'
  DIGEST     = 'sha256'
  ITERATIONS = 600_000
  LEGACY     = [ [ 'aes-128-cbc', 'MD5' ], [ 'aes-128-cbc', 'SHA256' ] ]

  module_function

  # The `openssl` command line that decrypts what encrypt returns.
  def openssl_command (base64: false)
    "openssl enc -d -#{CIPHER} -pbkdf2 -iter #{ITERATIONS} -md #{DIGEST}#{' -a' if base64}"
  end

  def encrypt (data, password)
    raise Error, 'Empty password.' if password.to_s.empty?
    salt   = OpenSSL::Random.random_bytes(8)
    cipher = OpenSSL::Cipher.new(CIPHER).encrypt
    pbkdf2(cipher, password, salt)
    MAGIC + salt + cipher.update(data.b) + cipher.final
  end

  # Returns the plain data (binary string) or raises Error. The format has no
  # MAC, so bad padding catches a wrong password only about 255 times in 256
  # per key derivation tried. The commands encrypt text, so the result must
  # also be valid UTF-8, which garbage from a wrong password practically never
  # is. (Data that is not UTF-8 can still be decrypted with `openssl enc -d`.)
  def decrypt (data, password)
    data = data.b
    unless data.start_with?(MAGIC) && data.bytesize >= 32 && (data.bytesize % 16).zero?
      raise Error, 'Not AES encrypted data (expected OpenSSL’s “Salted__” format).'
    end
    salt, body = data.byteslice(8, 8), data.byteslice(16..)

    derivations = [ ->(c) { pbkdf2(c, password, salt) } ]
    derivations += LEGACY.map { |_, md| ->(c) { c.pkcs5_keyivgen(password, salt, 1, md) } }
    ciphers = [ CIPHER ] + LEGACY.map(&:first)

    derivations.zip(ciphers) do |derive, name|
      cipher = OpenSSL::Cipher.new(name).decrypt
      derive.call(cipher)
      plain = begin
        cipher.update(body) + cipher.final
      rescue OpenSSL::Cipher::CipherError
        next
      end
      return plain if plain.dup.force_encoding('UTF-8').valid_encoding?
    end
    raise WrongPassword, 'Wrong password, or the data is damaged.'
  end

  # Base64 with 64 character lines, like `openssl enc -a`.
  def encrypt_base64 (text, password)
    [ encrypt(text, password) ].pack('m0').scan(/.{1,64}/).join("\n") + "\n"
  end

  def decrypt_base64 (text, password)
    b64 = text.to_s.gsub(/\s+/, '')
    raise Error, 'Not base64 encoded AES data.' unless b64.match?(%r{\A[A-Za-z0-9+/]+={0,2}\z})
    decrypt(b64.unpack1('m'), password)
  end

  def pbkdf2 (cipher, password, salt)
    material = OpenSSL::KDF.pbkdf2_hmac(password, salt: salt, iterations: ITERATIONS, length: cipher.key_len + cipher.iv_len, hash: DIGEST)
    cipher.key = material.byteslice(0, cipher.key_len)
    cipher.iv  = material.byteslice(cipher.key_len, cipher.iv_len)
  end
end
