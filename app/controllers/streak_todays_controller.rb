# frozen_string_literal: true

# The header's streak tooltip renders today's stored time; this frame refreshes it from Hackatime on hover.
class StreakTodaysController < ApplicationController
  REFRESH_INTERVAL = 1.minute

  def show
    refresh
  end

  private

  def refresh
    return if impersonating? || !current_user.hackatime_connected?
    return unless Rails.cache.write("streak-today-refresh:#{current_user.id}", true,
                                    expires_in: REFRESH_INTERVAL, unless_exist: true)

    Streaks::Backfill.call(current_user, limit: 1)
  # A frame response without the frame shows "Content missing", so any failure keeps the stored time.
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { user_id: current_user.id })
  end
end
