# frozen_string_literal: true

# One Slack huddle in the drops channel, built from its `huddle_thread` message and the edits Slack makes to it as people join and leave.
class SlackHuddle < ApplicationRecord
  DROP_EVERY = 90.minutes
  MIN_GAP = 10.minutes
  MIN_PRESENCE = 5.minutes
  # One person idling alone in a huddle would otherwise collect every drop.
  MIN_PEOPLE_FOR_DROP = 2

  has_many :slack_drops, dependent: :restrict_with_error

  scope :active, -> { where(ended_at: nil) }

  def self.observe!(channel_id:, thread_ts:, room:, joined_at: Time.current)
    return nil if room.blank? || room["id"].blank?

    huddle = find_or_initialize_by(room_id: room["id"])
    huddle.channel_id ||= channel_id
    huddle.thread_ts ||= thread_ts
    unscheduled = huddle.next_drop_at.nil?
    huddle.apply(room, joined_at: joined_at)
    huddle.save!
    huddle.schedule_drop if unscheduled
    huddle
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # Exponential gaps make drops a Poisson process: the average is DROP_EVERY, but nobody can predict the next one.
  def self.next_drop_at(from = Time.current)
    rng = Slack::DropRng.for("huddle-next", from.to_f)
    from + MIN_GAP + (-Math.log(1 - rng.rand) * (DROP_EVERY - MIN_GAP))
  end

  def self.enqueue_overdue_drops
    active.where(next_drop_at: ..1.minute.ago).find_each { |huddle| SlackHuddleDropJob.perform_later(huddle.id) }
  end

  def apply(room, joined_at: Time.current)
    if room["has_ended"] || room["date_end"].to_i.positive?
      self.ended_at ||= Time.current
      self.participants = {}
      return
    end

    ids = Array(room["participants"]).map(&:to_s)
    kept = participants.slice(*ids)
    (ids - kept.keys).each { |id| kept[id] = joined_at.iso8601 }
    self.participants = kept
    self.next_drop_at ||= self.class.next_drop_at
  end

  def schedule_drop
    return if ended? || next_drop_at.blank?

    SlackHuddleDropJob.set(wait_until: next_drop_at).perform_later(id)
  end

  # conversations.history carries the room as it is now, which covers edits whose events never reached us.
  def refresh!(client = Slack::Client.new)
    message = client.message(channel: channel_id, ts: thread_ts)
    if message&.dig("room").present?
      apply(message["room"])
    else
      self.ended_at ||= Time.current
      self.participants = {}
    end
    save!
  end

  def ended? = ended_at.present?

  def present_for?(slack_id, duration)
    joined = participants[slack_id.to_s]
    joined.present? && Time.iso8601(joined) <= duration.ago
  end

  # Only people with a verified account count, since anyone can make a second Slack account to sit in the huddle.
  def drop_eligible?
    present = participants.keys.select { |slack_id| present_for?(slack_id, MIN_PRESENCE) }
    return false if present.size < MIN_PEOPLE_FOR_DROP

    User.where(slack_id: present, suspended_at: nil).count(&:id_verified?) >= MIN_PEOPLE_FOR_DROP
  end
end
