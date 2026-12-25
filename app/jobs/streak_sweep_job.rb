# frozen_string_literal: true

class StreakSweepJob < ApplicationJob
  queue_as :default

  NUDGE_FROM_HOUR = 19
  # Local hours at which Hackatime time is pulled: before the evening nudge, before the day closes,
  # and after it closes, so time tracked in the last hour counts before the first recount of the new day.
  HACKATIME_SYNC_HOURS = [ 0, 18, 23 ].freeze

  def perform
    User.in_good_standing.where(aged_out: false)
        .merge(User.where("streak_days > 0").or(User.where.not(hackatime_access_token: nil))).find_each do |user|
      sweep(user)
    rescue StandardError => e
      Rails.logger.warn("[streaks] sweep failed for user #{user.id}: #{e.message}")
      Sentry.capture_exception(e, extra: { user_id: user.id })
    end
  end

  private

  def sweep(user)
    was = user.streak_days
    sync = hackatime_sync_due?(user)
    return if was.zero? && !sync

    Streaks::Backfill.call(user, recheck_days: recheck_days_for(user)) if sync
    # Recount first, since it knows about freezes: otherwise this could nudge someone whose gap was already covered.
    now = Streaks::Recount.call(user)
    return if was.zero?

    if now.zero?
      Notification.record!(
        user: user, kind: :streak, title: "Your #{was}-day streak ended",
        body: "Start a new one today!",
        path: Notification.routes.overview_path
      )
      return Notices.streak_ended(user, was: was)
    end

    return unless at_risk?(user) && !nudged_today?(user)

    Notification.record!(
      user: user, kind: :streak, title: "Your #{user.streak_days}-day streak is at risk",
      body: "You haven't tracked any time today, but any tracked work will keep it going.",
      path: Notification.routes.overview_path, payload: { "at_risk_on" => user.today.iso8601 }
    )
    Notices.streak_at_risk(user)
  end

  def hackatime_sync_due?(user)
    user.hackatime_connected? && HACKATIME_SYNC_HOURS.include?(local_hour(user))
  end

  # Once a day, since every rechecked day costs a Hackatime request.
  def recheck_days_for(user) = local_hour(user).zero? ? Streaks::Backfill::RECHECK_DAYS : 0

  def local_hour(user) = Time.current.in_time_zone(user.time_zone_or_default).hour

  # The job runs hourly, so every evening hour would otherwise nudge again.
  def nudged_today?(user)
    Notification.streak.where(user: user).exists?([ "payload->>'at_risk_on' = ?", user.today.iso8601 ])
  end

  # Checks `qualified?`, not row presence: 5 minutes tracked creates a row but doesn't save the streak.
  def at_risk?(user)
    return false if local_hour(user) < NUDGE_FROM_HOUR

    today = user.activity_days.find_by(on: user.today)
    today.blank? || !today.qualified?
  end
end
