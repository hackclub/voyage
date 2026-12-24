# frozen_string_literal: true

module Streaks
  class AwardFreezes
    # Returns the number of freezes awarded, 0 when the member already has the maximum.
    def self.call(user)
      user.with_lock do
        # Recounted first so earned freezes are spent on past missed days before the shortfall is measured.
        Recount.call(user, refresh_badges: false)
        shortfall = Recount::MAX_FREEZES - Recount.new(user).freeze_balance
        next 0 unless shortfall.positive?

        user.update_columns(
          streak_freezes_awarded: user.streak_freezes_awarded + shortfall,
          streak_freezes_awarded_on: user.today
        )
        Recount.call(user, refresh_badges: false)
        shortfall
      end
    end
  end
end
