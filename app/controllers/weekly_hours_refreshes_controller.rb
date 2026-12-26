# frozen_string_literal: true

class WeeklyHoursRefreshesController < ApplicationController
  throttle to: 1, within: 10.minutes, by: -> { current_user.id },
           with: -> { reject_form("You can refresh again once 10 minutes have passed.", weekly_path, status: :too_many_requests) }

  def create
    # One Hackatime request for each day since Monday.
    days = current_user.today.cwday
    alert = problem unless Streaks::Backfill.call(current_user, limit: days, recheck_days: days).ok?

    respond_to do |format|
      format.turbo_stream do
        streams = [ turbo_stream.replace(WeeklyQuestsComponent::ID, WeeklyQuestsComponent.new(user: current_user)) ]
        streams << turbo_stream.append_all("body", Ui::FlashComponent.new({ alert: alert })) if alert
        render turbo_stream: streams
      end
      format.html { redirect_to weekly_path, alert: alert }
    end
  end

  private

  def problem
    return "Hackatime didn't respond. You can try again in 10 minutes." if current_user.hackatime_connected?

    "Hackatime rejected your login. Reconnect it in settings."
  end

  def weekly_path = overview_path(book: "weekly")
end
