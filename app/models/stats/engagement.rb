# frozen_string_literal: true

module Stats
  # What active members did in the range: building, reviews, streaks, circuits, campaigns, social and the shop.
  class Engagement
    STREAK_BUCKETS = { "0" => 0..0, "1–2" => 1..2, "3–6" => 3..6, "7–13" => 7..13, "14+" => 14.. }.freeze

    def self.call(filter) = Stats.fetch(:engagement, filter) { new(filter).to_h }

    # Review wait for everyone, unaffected by the page's segment; also shown to members on their project page.
    def self.review_turnaround(since: 30.days.ago, through: nil)
      hours = ShipSnapshot.where(decided_at: since..through).pluck(:created_at, :decided_at)
                          .map { |shipped, decided| (decided - shipped) / 1.hour }
      { median_hours: Stats.median(hours)&.round, p90_hours: Stats.percentile(hours, 0.9)&.round,
        decided: hours.size }
    end

    def self.median_review_hours
      Rails.cache.fetch("review-turnaround", expires_in: Stats::CACHE_TTL) { review_turnaround[:median_hours] }
    end

    def initialize(filter)
      @filter = filter
      @window = filter.window
    end

    def to_h
      { active: active, building: building, review: review, streaks: streaks,
        circuits: circuits, campaigns: campaigns, social: social, shop: shop }
    end

    private

    attr_reader :filter, :window

    def ids = filter.users.select(:id)

    def active
      @active ||= VisitDay.where(user_id: ids, on: filter.starts_on..filter.ends_on).distinct.count(:user_id)
    end

    def per_active(count) = Stats.ratio(count, active)&.round(2)

    def building
      devlogs = Devlog.where(user_id: ids, created_at: window).count
      approved_seconds = HourReview.live.joins(:project)
                                   .where(created_at: window, projects: { user_id: ids }).sum(:approved_seconds)
      { devlogs: devlogs, devlogs_per_active: per_active(devlogs),
        projects: Project.where(user_id: ids, created_at: window).count,
        ships: ShipSnapshot.joins(:project).where(created_at: window, projects: { user_id: ids }).count,
        approved_hours: (approved_seconds / 3600.0).round(1) }
    end

    def review
      queue = Project.kept.awaiting_review
      oldest = queue.minimum(:shipped_at)
      self.class.review_turnaround(since: window.begin, through: window.end).merge(
        waiting: queue.count, oldest_wait_hours: oldest && ((Time.current - oldest) / 1.hour).round
      )
    end

    def streaks
      lengths = filter.users.pluck(:streak_days)
      STREAK_BUCKETS.transform_values { |range| lengths.count { |days| range.cover?(days) } }
    end

    def circuits
      weeks = CircuitWeek.where(starts_on: filter.starts_on..filter.ends_on, status: %i[completed missed])
                         .group(:status).count
      { members: CircuitMembership.active.where(user_id: ids).distinct.count(:user_id),
        weeks_completed: weeks.fetch("completed", 0), weeks_missed: weeks.fetch("missed", 0),
        completion: Stats.ratio(weeks.fetch("completed", 0), weeks.values.sum) }
    end

    def campaigns
      started = CampaignEnrollment.where(user_id: ids, started_at: window)
      { started: started.count, completed: started.where.not(completed_at: nil).count }
    end

    def social
      likes = Like.where(liker_type: "User", liker_id: ids, likeable_type: "Devlog", created_at: window).count
      follows = Follow.where(follower_type: "User", follower_id: ids, created_at: window).count
      comments = DevlogComment.where(author_id: ids, created_at: window).count +
                 ProfileComment.where(author_id: ids, created_at: window).count
      { likes: likes, follows: follows, comments: comments,
        per_active: per_active(likes + follows + comments) }
    end

    def shop
      orders = ShopOrder.counted.where(user_id: ids, created_at: window)
      earned = LedgerEntry.where(user_id: ids, created_at: window).where("coins > 0").sum(:coins)
      { orders: orders.count, buyers: orders.distinct.count(:user_id),
        buyer_share: Stats.ratio(orders.distinct.count(:user_id), active),
        coins_earned: earned, coins_spent: orders.sum(:total_coins) }
    end
  end
end
