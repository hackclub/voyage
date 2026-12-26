# frozen_string_literal: true

module Quests
  # Limits how often a member can refetch their weekly hours. `throttle` can't say when the next try is allowed.
  module HoursRefresh
    EVERY = 10.minutes

    # False when the member already refreshed within the limit.
    def self.claim!(user) = store.write(key(user), Time.current.to_i, expires_in: EVERY, unless_exist: true)

    def self.next_at(user)
      claimed_at = store.read(key(user))
      Time.zone.at(claimed_at) + EVERY if claimed_at
    end

    def self.key(user) = "weekly-hours-refresh:#{user.id}"
    private_class_method :key

    def self.store = Rails.application.config.rate_limit_store
    private_class_method :store
  end
end
