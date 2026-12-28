# frozen_string_literal: true

module Admin
  class HcbConnectionsController < BaseController
    def create
      credentials = request.env["omniauth.auth"]&.credentials
      if credentials.nil? || [ credentials.token, credentials.refresh_token, credentials.expires_at ].any?(&:blank?)
        return redirect_to admin_config_path, alert: "Couldn't connect HCB. Try again."
      end

      # Raises when this account can't open the organization.
      Hcb::Client.new(credentials.token).card_grants
      HcbConnection.connect!(user: current_user, access_token: credentials.token,
                             refresh_token: credentials.refresh_token, expires_at: Time.zone.at(credentials.expires_at))
      AdminAction.record(actor: current_user, target: current_user, action: "hcb.connected")
      CardGrantSweepJob.perform_later
      redirect_to admin_config_path, notice: "HCB connected."
    rescue Hcb::Refused
      redirect_to admin_config_path, alert: "This account can't see card grants for #{Hcb.config.organization}. " \
                                            "Reconnect with an account that's a manager there."
    rescue Hcb::Unavailable
      redirect_to admin_config_path, alert: "HCB didn't answer. Try again."
    end
  end
end
