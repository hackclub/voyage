# frozen_string_literal: true

module Quests
  # Weeks run Monday to Sunday in the member's own time zone.
  module Weekly
    Task = Data.define(:key, :name, :glyph, :coins, :xp, :target, :count) do
      def initialize(xp: 3, **) = super
    end

    TASKS = [
      Task.new(
        key: "weekly_devlog", name: "Post a devlog", glyph: "✎", coins: 1, target: 1,
        count: ->(user, times, _days) { user.devlogs.where.not(status: :rejected).where(created_at: times).count }
      ),
      Task.new(
        key: "weekly_comments", name: "Comment on 2 others' devlogs", glyph: "✉", coins: 1, target: 2,
        count: lambda do |user, times, _days|
          DevlogComment.joins(devlog: :project).where(author: user, created_at: times)
                       .where.not(projects: { user_id: user.id }).distinct.count(:devlog_id)
        end
      ),
      Task.new(
        key: "weekly_hours", name: "Track 5 hours on Hackatime", glyph: "⌛", coins: 1, target: 5,
        count: ->(user, _times, days) { tracked_seconds(user, on: days.first) / 3600 }
      ),
      Task.new(
        key: "weekly_cheer", name: "Like or follow 3 times", glyph: "♥", coins: 1, target: 3,
        count: lambda do |user, times, _days|
          Like.where(liker: user, created_at: times).count + Follow.where(follower: user, created_at: times).count
        end
      )
    ].freeze

    def self.week_of(on) = on.to_date.beginning_of_week(:monday)

    def self.tracked_seconds(user, on: user.today)
      user.activity_days.where(on: week_of(on)..(week_of(on) + 6)).sum(:seconds)
    end

    def self.resets_at(user, on: user.today) = (week_of(on) + 7).in_time_zone(user.time_zone_or_default)

    def self.board(user, on: user.today)
      monday = week_of(on)
      days = monday..(monday + 6)
      start = ActiveSupport::TimeZone[user.time_zone_or_default].local(monday.year, monday.month, monday.day)
      times = start...(start + 7.days)

      TASKS.map do |task|
        Standing.new(Quests::Task.new(key: task.key, name: task.name, glyph: task.glyph,
                                      coins: task.coins, xp: task.xp, target: task.target,
                                      done: ->(u) { task.count.call(u, times, days) }), user)
      end
    end

    # Safe to call repeatedly: one completion row per quest per week, and the ledger dedups on that row.
    def self.settle!(user, on: user.today)
      return unless user.can_earn?

      monday = week_of(on)
      return if Setting.current.program_over?(monday)

      board(user, on: on).select(&:complete?).each do |standing|
        completion = WeeklyQuestCompletion.create_or_find_by!(user: user, quest_key: standing.key, week_of: monday)
        LedgerEntry.grant!(user: user, kind: :weekly_quest, source: completion, coins: standing.coins,
                           xp: standing.coins + standing.xp, reason: standing.name)
      end
    end

    # Deleting a devlog, comment, like or follow can drop a paid quest back under its target; this reverses
    # those coins. `at` is when the deleted thing was made, so the right week is checked.
    def self.unsettle!(user, at:)
      on = at.in_time_zone(user.time_zone_or_default).to_date
      standings = board(user, on: on).index_by(&:key)

      WeeklyQuestCompletion.where(user: user, week_of: week_of(on)).find_each do |completion|
        standing = standings[completion.quest_key]
        next if standing.nil? || standing.complete?

        entry = LedgerEntry.live_grant(user: user, kind: :weekly_quest, source: completion)
        next if entry.nil?

        LedgerEntry.reverse!(entry, actor: nil, reason: "#{standing.name} no longer counts this week")
      end
    end
  end
end
