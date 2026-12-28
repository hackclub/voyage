# frozen_string_literal: true

require "omniauth-oauth2"

module OmniAuth
  module Strategies
    # Connects the one HCB account that pays card grants. It never signs anyone in, so it reads no profile;
    # HCB would refuse /user anyway without the users:read scope.
    class Hcb < OmniAuth::Strategies::OAuth2
      option :name, "hcb"

      option :client_options, {
        site: "https://hcb.hackclub.com",
        authorize_url: "/api/v4/oauth/authorize",
        token_url: "/api/v4/oauth/token",
        auth_scheme: :request_body
      }

      option :scope, "restricted card_grants:read card_grants:write"
      option :pkce, true

      uid { "hcb" }

      def callback_url
        options[:redirect_uri] || (full_host + callback_path)
      end
    end
  end
end

OmniAuth.config.add_camelization "hcb", "Hcb"
