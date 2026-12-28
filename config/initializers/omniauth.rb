# frozen_string_literal: true

require Rails.root.join("lib/omniauth/strategies/hackatime")
require Rails.root.join("lib/omniauth/strategies/lapse")
require Rails.root.join("lib/omniauth/strategies/slack")
require Rails.root.join("lib/omniauth/strategies/hcb")
require Rails.root.join("lib/canonical_host")

HACK_CLUB_OIDC_DEFAULT_SCOPES = %w[openid email verification_status].freeze

HACK_CLUB_OIDC_SCOPES =
  (HACK_CLUB_OIDC_DEFAULT_SCOPES + ENV.fetch("HACKCLUB_SCOPES", "").split)
    .uniq.map(&:to_sym).freeze

hca = Rails.application.config.hack_club_auth
hackatime = Rails.application.config.hackatime
lapse = Rails.application.config.lapse
slack = Rails.application.config.slack
hcb = Rails.application.config.hcb
app_url = Rails.application.config.app_url

# Must run before OmniAuth or sign-in fails as csrf_detected.
if Rails.env.development? || ENV["CANONICAL_HOST_REDIRECT"] == "true"
  Rails.application.config.middleware.use CanonicalHost, app_url
end

Rails.application.config.middleware.use OmniAuth::Builder do
  provider :openid_connect,
           name: :hack_club,
           issuer: hca.base_url,
           discovery: true,
           scope: HACK_CLUB_OIDC_SCOPES,
           response_type: :code,
           client_options: {
             identifier: hca.client_id,
             secret: hca.client_secret,
             redirect_uri: "#{app_url}/auth/hack_club/callback"
           }

  provider :hackatime,
           hackatime.client_id,
           hackatime.client_secret,
           client_options: {
             site: hackatime.base_url,
             authorize_url: "/oauth/authorize",
             token_url: "/oauth/token"
           },
           redirect_uri: "#{app_url}/auth/hackatime/callback"

  provider :lapse,
           lapse.client_id,
           lapse.client_secret,
           client_options: {
             site: lapse.base_url,
             authorize_url: "/api/auth/authorize",
             token_url: "/api/auth/token",
             auth_scheme: :request_body
           },
           redirect_uri: "#{app_url}/auth/lapse/callback"

  provider :slack,
           slack.client_id,
           slack.client_secret,
           redirect_uri: "#{app_url}/auth/slack/callback"

  provider :hcb,
           hcb.client_id,
           hcb.client_secret,
           client_options: { site: hcb.base_url },
           redirect_uri: "#{app_url}/auth/hcb/callback"
end

# Request phase must be a POST with a CSRF token, stopping a third-party page from kicking a user through a login flow.
OmniAuth.config.allowed_request_methods = [ :post ]
OmniAuth.config.request_validation_phase = OmniAuth::AuthenticityTokenProtection.new(key: :_csrf_token)

OmniAuth.config.logger = Rails.logger

if Rails.env.development?
  booted_at = Time.current

  OmniAuth.config.before_request_phase = lambda do |env|
    next unless env["omniauth.strategy"].respond_to?(:name)
    next unless env["omniauth.strategy"].name.to_s == "hack_club"

    Rails.logger.info(
      "[hack_club] this process sends scope=#{HACK_CLUB_OIDC_SCOPES.join(' ')} " \
      "(booted #{booted_at.strftime('%H:%M:%S')}, #{(Time.current - booted_at).to_i}s ago). " \
      "If that is not what config/initializers/omniauth.rb says, restart the server."
    )
  end
end

# Never render a provider's raw error text.
OmniAuth.config.on_failure = ->(env) { SessionsController.action(:failure).call(env) }

OmniAuth.config.failure_raise_out_environments = []
