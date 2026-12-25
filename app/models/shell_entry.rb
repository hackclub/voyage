# frozen_string_literal: true

# Silver shells: a gameplay currency kept apart from ledger_entries, so it never counts toward coins,
# levels or held coins. Earned amounts are positive, spent amounts negative, and the balance is the sum.
class ShellEntry < ApplicationRecord
  WEEKLY_CAP = 150
  # For each game, over a day in the member's time zone.
  DAILY_CAP = 25

  belongs_to :user
  belongs_to :source, polymorphic: true, optional: true

  enum :kind, { arcade_reward: 0, message_boat: 1 }, validate: true

  validates :amount, numericality: { only_integer: true, other_than: 0 }

  # Pays `amount` for the run, cut down to what is left of the game's daily cap and of this week's cap.
  # Returns the shells paid.
  def self.reward!(run, amount)
    return 0 unless amount.positive?

    week = Quests::Weekly.week_of(run.created_at)
    run.user.with_lock do
      earned = where(user: run.user, kind: :arcade_reward, week: week).sum(:amount)
      paid = [ amount, WEEKLY_CAP - earned, DAILY_CAP - earned_today(run.user, run.game) ].min
      return 0 unless paid.positive?

      create!(user: run.user, kind: :arcade_reward, source: run, amount: paid, week: week)
      paid
    end
  end

  # The caller holds the user row lock and has checked the balance.
  def self.spend!(user:, amount:)
    create!(user: user, kind: :message_boat, amount: -amount, week: Quests::Weekly.week_of(Time.current))
  end

  def self.earned_this_week(user, at: Time.current)
    where(user: user, kind: :arcade_reward, week: Quests::Weekly.week_of(at)).sum(:amount)
  end

  def self.earned_today(user, game)
    today = Time.current.in_time_zone(user.time_zone_or_default).all_day
    where(user: user, kind: :arcade_reward, source: user.arcade_runs.where(game: game, created_at: today)).sum(:amount)
  end
end
