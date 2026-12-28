# frozen_string_literal: true

module Hcb
  class Client
    include HttpJsonClient

    API = "/api/v4"
    WRITE_TIMEOUT = 30

    def self.refresh(refresh_token)
      connection = Faraday.new(url: Hcb.config.base_url) do |f|
        f.request :url_encoded
        f.response :json
        f.options.timeout = TIMEOUT
        f.options.open_timeout = OPEN_TIMEOUT
      end
      response = connection.post("#{API}/oauth/token", grant_type: "refresh_token", refresh_token: refresh_token,
                                                       client_id: Hcb.config.client_id,
                                                       client_secret: Hcb.config.client_secret)
      body = response.body.is_a?(Hash) ? response.body : {}
      return body if response.success? && body["access_token"].present? && body["refresh_token"].present?
      raise RefreshRefused, "HCB ended the connection. Reconnect it." if body["error"] == "invalid_grant"

      raise Unavailable, "HCB didn't refresh the access token (#{response.status})."
    rescue Faraday::Error => e
      raise Unavailable, "HCB didn't answer: #{e.message}"
    end

    def initialize(access_token = HcbConnection.access_token!)
      @access_token = access_token
    end

    # Newest first.
    def card_grants = call(:get, organization_grants_path)

    def card_grant(id) = call(:get, grant_path(id))

    # merchant_lock is one comma-separated string; HCB drops a JSON array.
    def create_card_grant(amount_cents:, email:, purpose:, instructions:, invite_message:, merchant_ids:,
                          pre_authorization_required:)
      call(:post, organization_grants_path,
           { amount_cents: amount_cents, email: email, purpose: purpose, instructions: instructions,
             invite_message: invite_message, merchant_lock: merchant_ids.join(","),
             pre_authorization_required: pre_authorization_required })
    end

    def update_card_grant(id, purpose:, instructions:, merchant_ids:)
      call(:patch, grant_path(id),
           { purpose: purpose, instructions: instructions, merchant_lock: merchant_ids.join(",") })
    end

    def top_up(id, amount_cents:) = call(:post, "#{grant_path(id)}/topup", { amount_cents: amount_cents })

    private

    def organization_grants_path = "#{API}/organizations/#{ERB::Util.url_encode(Hcb.config.organization)}/card_grants"

    def grant_path(id) = "#{API}/card_grants/#{ERB::Util.url_encode(id)}"

    def call(verb, path, body = nil)
      response = connection.run_request(verb, path, body, nil) do |request|
        request.options.timeout = WRITE_TIMEOUT unless verb == :get
      end
      return response.body if response.success?

      message = error_message(response)
      raise Unavailable, message if response.status >= 500

      raise Refused.new(response.status, message)
    rescue Faraday::Error => e
      raise Unavailable, "HCB didn't answer: #{e.message}"
    end

    def error_message(response)
      body = response.body.is_a?(Hash) ? response.body : {}
      details = Array(body["messages"]).compact_blank.join(" ").presence || body["error"].presence
      "HCB answered #{response.status}#{": #{details}" if details}".truncate(500)
    end

    def connection = @connection ||= build_json_connection(url: Hcb.config.base_url, token: @access_token)
  end
end
