# frozen_string_literal: true

class SlackDropPostJob < SlackApiJob
  def perform(drop_id)
    drop = SlackDrop.find_by(id: drop_id)
    return if drop.nil? || drop.message_ts.present? || !SlackDrop.enabled?

    text = drop.text.presence || drop.announcement
    drop.update!(text: text)
    client = Slack::Client.new
    rng = Slack::DropRng.for("drop-post", drop.id, drop.created_at&.to_f)
    ts = post_with_signal(client, drop, text, rng)
    drop.update!(message_ts: ts)
  end

  private

  def post_with_signal(client, drop, text, rng)
    unless signal?(drop, rng)
      return client.post_message(channel: drop.channel_id, thread_ts: drop.thread_ts,
                                 text: text, blocks: drop.blocks(text))
    end

    delay = signal_delay(rng)
    signaled = drop.thread_ts.present? && set_status(client, drop)

    if signaled
      sleep(delay) if delay.positive?
      return client.post_message(channel: drop.channel_id, thread_ts: drop.thread_ts,
                                 text: text, blocks: drop.blocks(text))
    end

    ts = client.post_message(channel: drop.channel_id, thread_ts: drop.thread_ts,
                             text: SlackDrop.sample_line(:drop_typing, coins: drop.coins, rng: rng))
    sleep(delay) if delay.positive?
    client.update_message(channel: drop.channel_id, ts: ts, text: text, blocks: drop.blocks(text))
    ts
  end

  def signal?(drop, rng)
    config = Rails.application.config.slack_drops
    status = config[:status]
    return false if status.nil? || status[:enabled] == false
    return false unless Setting.current.slack_drop_status_enabled?

    level = Slack::DropBehavior.new.level_for(Setting.current)
    chance = status[:"chance_#{level}"].to_f
    chance.positive? && rng.rand < chance
  end

  def signal_delay(rng)
    status = Rails.application.config.slack_drops[:status] || {}
    min, max = [ status[:delay_seconds_min].to_f, status[:delay_seconds_max].to_f ].minmax
    return 0 if max <= 0

    min + (rng.rand * (max - min))
  end

  def set_status(client, drop)
    status = Rails.application.config.slack_drops.dig(:status, :text).presence || "is counting coins..."
    client.set_status(channel: drop.channel_id, thread_ts: drop.thread_ts, status: status)
    true
  rescue Slack::Client::Error
    false
  end
end
