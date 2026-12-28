# frozen_string_literal: true

# The one HCB account that pays card grants. HCB's access tokens last two hours and each refresh token works once.
class HcbConnection < ApplicationRecord
  REFRESH_BEFORE = 5.minutes

  belongs_to :connected_by, class_name: "User"

  encrypts :access_token
  encrypts :refresh_token

  def self.current = order(:id).last

  def self.connect!(user:, access_token:, refresh_token:, expires_at:)
    (current || new).tap do |connection|
      connection.update!(connected_by: user, access_token: access_token, refresh_token: refresh_token,
                         expires_at: expires_at)
    end
  end

  def self.access_token!
    connection = current or raise Hcb::NotConnected, "HCB isn't connected."
    connection.fresh_access_token
  end

  # The row stays locked through the refresh, so two jobs never spend the same refresh token.
  def fresh_access_token
    return access_token unless expiring?

    with_lock do
      refresh! if expiring?
      access_token
    end
  rescue ActiveRecord::RecordNotFound
    raise Hcb::NotConnected, "HCB isn't connected."
  rescue Hcb::RefreshRefused => e
    if self.class.where(id: id, updated_at: updated_at).delete_all.positive?
      Notices.hcb_disconnected
    end
    raise Hcb::NotConnected, e.message
  end

  private

  def expiring? = expires_at <= REFRESH_BEFORE.from_now

  def refresh!
    tokens = Hcb::Client.refresh(refresh_token)
    update!(access_token: tokens.fetch("access_token"), refresh_token: tokens.fetch("refresh_token"),
            expires_at: tokens.fetch("expires_in").to_i.seconds.from_now)
  end
end
