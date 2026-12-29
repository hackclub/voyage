# frozen_string_literal: true

class SlackChatterJob < SlackApiJob
  def perform(channel:, text:, thread_ts: nil)
    return unless SlackDrop.enabled?

    Slack::Client.new.post_message(channel: channel, thread_ts: thread_ts, text: text)
  end
end
