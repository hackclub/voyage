# frozen_string_literal: true

require "openssl"

module Slack
  # Secret-salted PRNG so behavior can't be predicted from the public source alone.
  class DropRng
    class << self
      def for(*parts)
        digest = OpenSSL::HMAC.digest("SHA256", secret, parts.map(&:to_s).join("\0"))
        Random.new(digest.unpack1("Q>"))
      end

      private

      def secret
        ENV["SLACK_DROPS_SECRET"].presence ||
          Rails.application.credentials.dig(:slack, :drops_secret).presence ||
          Rails.application.secret_key_base.to_s
      end
    end
  end
end
