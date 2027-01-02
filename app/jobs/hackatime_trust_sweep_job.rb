# frozen_string_literal: true

# Hackatime has no ban webhook, and the check made on a visit misses members who stopped visiting.
class HackatimeTrustSweepJob < ApplicationJob
  MAX_FAILURES_IN_A_ROW = 3

  queue_as :default
  limits_concurrency to: 1, key: "hackatime-trust-sweep", duration: 30.minutes, on_conflict: :discard

  def perform
    failures = 0
    User.where(id: Project.submitted.select(:user_id)).where.not(hackatime_user_id: [ nil, "" ]).find_each do |user|
      check(user)
      failures = 0
    rescue StandardError => e
      Rails.logger.warn("[hackatime] trust sweep failed for user #{user.id}: #{e.message}")
      failures += 1
      next if failures < MAX_FAILURES_IN_A_ROW

      Sentry.capture_exception(e, extra: { user_id: user.id })
      break
    end
  end

  private

  # The public level reports yellow as blue, so it is only stored when a ban starts or ends.
  def check(user)
    level = Hackatime::Client.public_trust_level(user.hackatime_user_id)
    return if level.blank? || (level == User::HACKATIME_BANNED_LEVEL) == user.hackatime_banned?

    user.record_hackatime_trust!(level)
  end
end
