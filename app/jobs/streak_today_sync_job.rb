# frozen_string_literal: true

# StreakSweepJob only pulls Hackatime at 00:00, 18:00 and 23:00 local, so between those the overview can say
# nothing was tracked today. This pulls today alone: one Hackatime request.
class StreakTodaySyncJob < ApplicationJob
  INTERVAL = 10.minutes

  queue_as :default
  queue_with_priority 10
  limits_concurrency to: 1, key: ->(user_id) { "streak-today-#{user_id}" }, on_conflict: :discard

  discard_on ActiveRecord::RecordNotFound

  def self.enqueue_for(user)
    return unless user.hackatime_connected?
    return if user.activity_days.find_by(on: user.today)&.qualified?
    return unless Rails.cache.write("streak-today-sync:#{user.id}", true, expires_in: INTERVAL, unless_exist: true)

    perform_later(user.id)
  end

  def perform(user_id)
    Streaks::Backfill.call(User.find(user_id), limit: 1)
  end
end
