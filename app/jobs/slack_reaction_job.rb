# frozen_string_literal: true

class SlackReactionJob < SlackApiJob
  def perform(channel:, ts:, emoji:)
    return unless SlackDrop.enabled?
    return if emoji.blank?

    Slack::Client.new.add_reaction(channel: channel, ts: ts, name: emoji)
  end
end
