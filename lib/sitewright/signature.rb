# frozen_string_literal: true

require "openssl"

module ::Sitewright
  # The same signature the Sitewright WordPress and Piwigo plugins check:
  # HMAC-SHA256(secret, METHOD "\n" route "\n" t "\n" nonce "\n" sha256(raw body)), sent as "X-Sitewright-Signature: t=..,n=..,s=..".
  module Signature
    WINDOW = 300
    HEADER = /\At=(\d{1,12}),n=([a-f0-9]{8,64}),s=([a-f0-9]{64})\z/

    class Error < StandardError
      attr_reader :status
      def initialize(message, status = 401)
        super(message)
        @status = status
      end
    end

    def self.sign(secret, method, route, t, nonce, body)
      OpenSSL::HMAC.hexdigest(
        "SHA256",
        secret,
        "#{method.to_s.upcase}\n#{route}\n#{t}\n#{nonce}\n#{OpenSSL::Digest::SHA256.hexdigest(body.to_s)}",
      )
    end

    # Returns the nonce (the caller must refuse one it has seen before). Never says which part was wrong beyond the three messages Sitewright knows.
    def self.verify!(secret:, method:, route:, header:, body:, now: Time.now.to_i)
      raise Error.new("Bad signature") if secret.to_s.length < 32
      m = HEADER.match(header.to_s) or raise Error.new("Bad signature")
      raise Error.new("Stale signature") if (now - m[1].to_i).abs > WINDOW
      expected = sign(secret, method, route, m[1], m[2], body)
      raise Error.new("Bad signature") if !OpenSSL.fixed_length_secure_compare(expected, m[3])
      m[2]
    end
  end
end
