# frozen_string_literal: true

class WeeklyHoursRefreshesController < ApplicationController
  def create
    alert = refresh

    respond_to do |format|
      format.turbo_stream do
        # Morphed, so the live region stays in the page and screen readers announce the new hours.
        streams = [ turbo_stream.replace(WeeklyQuestsComponent::ID, WeeklyQuestsComponent.new(user: current_user), method: :morph) ]
        streams << turbo_stream.append_all("body", Ui::FlashComponent.new({ alert: alert })) if alert
        render turbo_stream: streams
      end
      format.html { redirect_to overview_path(book: "weekly"), alert: alert }
    end
  end

  private

  # Returns the message to show when nothing was refreshed.
  def refresh
    return "You can refresh again once 10 minutes have passed." unless Quests::HoursRefresh.claim!(current_user)

    # One Hackatime request for each day since Monday.
    days = current_user.today.cwday
    return if Streaks::Backfill.call(current_user, limit: days, recheck_days: days).ok?
    return "Hackatime didn't respond. You can try again in 10 minutes." if current_user.hackatime_connected?

    "Hackatime rejected your login. Reconnect it in settings."
  end
end
