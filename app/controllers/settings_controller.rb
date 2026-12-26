# frozen_string_literal: true

class SettingsController < ApplicationController
  TABS = %w[profile preferences].freeze

  throttle to: 5, within: 1.hour, only: :export, by: -> { current_user.id },
           with: -> { redirect_to settings_path, alert: "You can download your data 5 times an hour. Try again later." }

  def show
    @tab = params[:tab].presence_in(TABS) || TABS.first
    @avatar_parts = Avatar.normalize(current_user.avatar_parts.presence || Avatar::DEFAULT,
                                     unlocked: current_user.unlocked_keys(:avatar_part))
    @pinned = current_user.badges.pinned
  end

  def update
    # Each panel is its own form, so a param that wasn't sent leaves that panel's settings alone.
    wanted = params.permit(:show_on_leaderboards, notices: [], notification_kinds: [])
    current_user.keep_notices!(wanted[:notices]) if wanted.key?(:notices)
    current_user.keep_notification_kinds!(wanted[:notification_kinds]) if wanted.key?(:notification_kinds)
    current_user.show_on_leaderboards!(wanted[:show_on_leaderboards] == "1") if wanted.key?(:show_on_leaderboards)

    redirect_to settings_path(tab: "preferences"), notice: "Saved."
  end

  def export
    return redirect_to settings_path, alert: "Admins can't download someone else's data." if impersonating?

    export = UserDataExport.new(current_user)
    send_data export.to_json, filename: export.filename, type: :json, disposition: :attachment
  end
end
