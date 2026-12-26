# frozen_string_literal: true

module HttpJsonClient
  TIMEOUT = 10
  OPEN_TIMEOUT = 5

  # keep_alive suits a client that sends many requests to one host and is then thrown away.
  def build_json_connection(url:, token:, raise_on_status: false, keep_alive: false)
    Faraday.new(url: url) do |f|
      f.adapter :net_http_persistent if keep_alive
      f.request :json
      f.response :json
      f.response :raise_error if raise_on_status
      f.headers["Authorization"] = "Bearer #{token}"
      f.headers["Accept"] = "application/json"
      f.options.timeout = TIMEOUT
      f.options.open_timeout = OPEN_TIMEOUT
    end
  end

  def retry_after(response, default:)
    header = response.headers["retry-after"]
    return default if header.blank?

    header.to_i.clamp(1, 300)
  rescue StandardError
    default
  end
end
