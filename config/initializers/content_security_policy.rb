# frozen_string_literal: true

Rails.application.configure do
  # Chrome checks every redirect after a form POST against form-action, so each OAuth provider's host must be listed.
  auth_hosts = [
    Rails.application.config.hack_club_auth.base_url,
    Rails.application.config.hackatime.base_url,
    Rails.application.config.lapse.base_url,
    Rails.application.config.lapse.site_url,
    "https://slack.com",
    Rails.application.config.slack.workspace_url,
    Rails.application.config.hcb.base_url
  ].compact_blank

  config.content_security_policy do |policy|
    policy.default_src      :self
    policy.script_src       :self
    policy.style_src        :self
    # A nonce can't attach to an attribute; this doesn't weaken style-src on elements and can't run script.
    policy.style_src_attr   :unsafe_inline
    policy.img_src          :self, :data, :blob, Rails.application.config.x.storage_public_url, "https://assets.hackclub.com",
                            *Rails.application.config.lapse.media_hosts
    policy.font_src         :self
    policy.media_src        :self, :data, :blob, Rails.application.config.x.storage_public_url,
                            *Rails.application.config.lapse.media_hosts
    policy.connect_src      :self, Rails.application.config.app_url.sub(/\Ahttps?/, config.force_ssl ? "wss" : "ws")
    policy.form_action      :self, *auth_hosts
    policy.frame_ancestors  :self
    policy.base_uri         :self
    policy.object_src       :none
  end

  # Nonce is per-response, not per-session: the session id is nil for signed-out visitors.
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]

  config.content_security_policy_report_only = ENV["CSP_REPORT_ONLY"].present?
end
