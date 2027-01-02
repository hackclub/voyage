# frozen_string_literal: true

module Hackatime
  # Uses an admin API key with only the users:read scope.
  class AdminClient
    include HttpJsonClient

    # Hackatime accepts 2000 ids, but they travel in the query string and Puma refuses one over 10 KB.
    MAX_IDS = 500

    def self.configured? = Rails.application.config.hackatime.admin_api_key.present?

    # Returns { "account id" => "red" }, leaving out accounts Hackatime doesn't have.
    def trust_levels(accounts)
      response = connection.get("/api/admin/v1/user/info_batch", { ids: accounts.join(",") })
      users = response.body.is_a?(Hash) ? response.body["users"] : nil
      raise Client::Error, "Hackatime sent no user list" unless users.is_a?(Array)

      users.to_h { |user| [ user["id"].to_s, user["trust_level"] ] }
    rescue Faraday::Error => e
      raise Client::Error, "Hackatime trust lookup failed: #{e.message}"
    end

    private

    def connection
      config = Rails.application.config.hackatime
      @connection ||= build_json_connection(url: config.base_url, token: config.admin_api_key, raise_on_status: true)
    end
  end
end
