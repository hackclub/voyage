# frozen_string_literal: true

# Hackatime has no ban webhook, and the check made on a visit misses members who stopped visiting.
class HackatimeTrustSweepJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "hackatime-trust-sweep", duration: 30.minutes, on_conflict: :discard

  def perform
    return Rails.logger.warn("[hackatime] trust sweep skipped: no admin API key") unless Hackatime::AdminClient.configured?

    client = Hackatime::AdminClient.new
    User.where(id: Project.submitted.select(:user_id)).where.not(hackatime_user_id: [ nil, "" ])
        .find_in_batches(batch_size: Hackatime::AdminClient::MAX_IDS) do |users|
      levels = client.trust_levels(users.map(&:hackatime_user_id))
      users.each { |user| record(user, levels[user.hackatime_user_id]) }
    end
  end

  private

  def record(user, level)
    user.record_hackatime_trust!(level)
  rescue StandardError => e
    Rails.logger.warn("[hackatime] recording trust for user #{user.id} failed: #{e.message}")
    Sentry.capture_exception(e, extra: { user_id: user.id })
  end
end
