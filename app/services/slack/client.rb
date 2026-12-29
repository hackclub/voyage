# frozen_string_literal: true

module Slack
  class Client
    include HttpJsonClient
    class Error < StandardError; end

    class Refused < Error
      attr_reader :code

      def initialize(code, method)
        @code = code.to_s
        super("Slack refused #{method}: #{@code}")
      end
    end

    class RateLimited < Error
      attr_reader :retry_after

      def initialize(retry_after)
        @retry_after = retry_after
        super("Slack rate limited this request, retry in #{retry_after}s")
      end
    end

    class NotConfigured < Error; end
    class Unavailable < Error; end

    UNREACHABLE = %w[
      users_not_found user_not_found user_not_visible account_inactive
      channel_not_found cannot_dm_bot is_bot not_in_channel
    ].freeze

    DEFAULT_RETRY_AFTER = 30

    def self.configured? = Rails.application.config.slack.token.present?

    def initialize(token: nil, base_url: nil)
      @token = token || Rails.application.config.slack.token
      raise NotConfigured, "no Slack bot token" if @token.blank?

      @base_url = base_url || Rails.application.config.slack.base_url
    end

    def lookup_by_email(email)
      return nil if email.blank?

      call(:get, "users.lookupByEmail", email: email).dig("user", "id")
    rescue Refused => e
      raise unless UNREACHABLE.include?(e.code)

      nil
    end

    # `tz` on this call settles the streak's local-day boundary rather than guessing from a browser.
    AVATAR_SIZES = %w[image_512 image_192 image_72 image_48].freeze

    Profile = Data.define(:id, :handle, :time_zone, :avatar_url)

    def info(slack_id)
      user = call(:get, "users.info", user: slack_id)["user"] || {}

      Profile.new(
        id: user["id"],
        handle: user.dig("profile", "display_name").presence || user["name"].presence,
        time_zone: user["tz"].presence,
        avatar_url: AVATAR_SIZES.filter_map { |key| user.dig("profile", key).presence }.first
      )
    rescue Refused => e
      raise unless UNREACHABLE.include?(e.code)

      nil
    end

    def post_message(channel:, text:, blocks: nil, thread_ts: nil, username: nil, icon_url: nil)
      body = { channel: channel, text: text }
      body[:blocks] = blocks if blocks.present?
      body[:thread_ts] = thread_ts if thread_ts.present?
      body[:username] = username if username.present?
      body[:icon_url] = icon_url if icon_url.present?
      body[:unfurl_links] = false
      body[:unfurl_media] = false

      call(:post, "chat.postMessage", **body)["ts"]
    end

    def open_dm(user)
      call(:post, "conversations.open", users: user).dig("channel", "id")
    end

    def post_ephemeral(channel:, user:, text:, blocks: nil, thread_ts: nil)
      body = { channel: channel, user: user, text: text }
      body[:blocks] = blocks if blocks.present?
      body[:thread_ts] = thread_ts if thread_ts.present?

      call(:post, "chat.postEphemeral", **body)
    end

    def add_reaction(channel:, ts:, name:)
      call(:post, "reactions.add", channel: channel, timestamp: ts, name: name)
    rescue Refused => e
      raise unless %w[already_reacted no_reaction invalid_name message_not_found].include?(e.code)
    end

    # Closest available typing-like indicator. Works in thread contexts; failures are non-fatal to callers.
    def set_status(channel:, thread_ts:, status:)
      call(:post, "assistant.threads.setStatus", channel_id: channel, thread_ts: thread_ts, status: status)
    end

    def update_message(channel:, ts:, text:, blocks: nil)
      body = { channel: channel, ts: ts, text: text }
      body[:blocks] = blocks if blocks.present?

      call(:post, "chat.update", **body)
    end

    # The bot must already be in the channel, with channels:write.invites (groups:write.invites for private ones).
    def invite(channel:, user:)
      call(:post, "conversations.invite", channel: channel, users: user)
    end

    def history(channel:, oldest:, limit: 100)
      call(:get, "conversations.history", channel: channel, oldest: oldest.to_f.to_s, limit: limit)["messages"] || []
    end

    def message(channel:, ts:)
      call(:get, "conversations.history", channel: channel, latest: ts, oldest: ts,
                                          inclusive: true, limit: 1)["messages"]&.first
    end

    # Needs a user token with users.profile:write; a bot token cannot change anyone's photo. Multipart, so it
    # goes through Net::HTTP rather than the JSON connection.
    def set_photo(png)
      uri = URI.parse("#{@base_url}/users.setPhoto")
      request = Net::HTTP::Post.new(uri)
      request["Authorization"] = "Bearer #{@token}"
      boundary = SecureRandom.hex(16)
      request["Content-Type"] = "multipart/form-data; boundary=#{boundary}"
      request.body = "--#{boundary}\r\nContent-Disposition: form-data; name=\"image\"; filename=\"avatar.png\"\r\n" \
                     "Content-Type: image/png\r\n\r\n#{png.b}\r\n--#{boundary}--\r\n"

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                 open_timeout: HttpJsonClient::OPEN_TIMEOUT, read_timeout: HttpJsonClient::TIMEOUT) do |http|
        http.request(request)
      end
      raise RateLimited, response["retry-after"].to_i.clamp(1, 300) if response.code == "429"

      body = JSON.parse(response.body)
      raise Refused.new(body["error"], "users.setPhoto") unless body["ok"]

      body
    rescue JSON::ParserError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError => e
      raise Error, "Slack request to users.setPhoto failed: #{e.message}"
    end

    # Invalidates the token this client was built with, so a disconnected member's user token dies at Slack too.
    def revoke
      call(:post, "auth.revoke")
    end

    private

    def call(verb, method, **params)
      response = verb == :get ? connection.get(method, params) : connection.post(method, params)
      body = response.body

      raise RateLimited, retry_after(response) if response.status == 429

      unless body.is_a?(Hash)
        raise Error, "Slack returned #{body.class} from #{method}, expected an object"
      end

      raise Refused.new(body["error"], method) unless body["ok"]

      body
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Unavailable, "Slack request to #{method} failed: #{e.message}"
    rescue Faraday::Error => e
      raise Error, "Slack request to #{method} failed: #{e.message}"
    end

    def retry_after(response) = super(response, default: DEFAULT_RETRY_AFTER)

    def connection
      @connection ||= build_json_connection(url: @base_url, token: @token)
    end
  end
end
