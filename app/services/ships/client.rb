# frozen_string_literal: true

module Ships
  # Approved projects from every Hack Club program: https://ships.hackclub.com/docs
  class Client
    include HttpJsonClient
    class Error < StandardError; end

    PAGE_SIZE = 100
    Listing = Data.define(:ships, :truncated)

    def initialize(api_key: Rails.application.config.ships.api_key, base_url: Rails.application.config.ships.base_url)
      @api_key = api_key
      @base_url = base_url
    end

    # "ships" have this code URL, and "related" are elsewhere in the same repository.
    def lookup(code_url)
      data = get("ships/lookup", code_url: code_url)["data"]
      raise Error, "Ships sent an unexpected answer" unless data.is_a?(Hash)

      data
    end

    # Newest first. The API combines the filters with AND.
    def list(**filters)
      body = get("ships", limit: PAGE_SIZE, **filters)
      Listing.new(ships: Array(body["data"]), truncated: body.dig("pagination", "has_more") == true)
    end

    private

    def get(path, params)
      response = connection.get(path, params)
      raise Error, "Ships rate limit reached" if response.status == 429
      raise Error, "Ships answered #{response.status}" unless response.success?
      raise Error, "Ships sent an unexpected answer" unless response.body.is_a?(Hash)

      response.body
    rescue Faraday::Error => e
      raise Error, "Ships request failed (#{e.class.name.demodulize})"
    end

    def connection
      @connection ||= build_json_connection(url: "#{@base_url}/", token: @api_key, keep_alive: true).tap do |f|
        f.headers.delete("Authorization") if @api_key.blank?
        f.headers["User-Agent"] = SafeHttp::USER_AGENT
      end
    end
  end
end
