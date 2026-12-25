# frozen_string_literal: true

# Up to fourteen Hackatime API calls, so it only ever runs off the request thread.
class StreaksBackfillJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(user_id, recheck: false)
    Streaks::Backfill.call(User.find(user_id), recheck_days: recheck ? Streaks::Backfill::RECHECK_DAYS : 0)
  end
end
