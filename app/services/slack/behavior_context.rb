# frozen_string_literal: true

module Slack
  # Read-only decision context passed to Slack::BotAction classes.
  class BehaviorContext
    attr_reader :config, :setting, :now, :event, :text, :message_kind, :huddle,
                :score, :level

    def initialize(config:, setting:, now:, event:, text:, message_kind:, huddle:,
                   huddle_eligible:, score:, level:, new_participant:, rng:)
      @config = config
      @setting = setting
      @now = now
      @event = event
      @text = text.to_s
      @message_kind = message_kind
      @huddle = huddle
      @huddle_eligible = huddle_eligible
      @score = score
      @level = level
      @new_participant = new_participant
      @rng = rng
    end

    def huddle? = !@huddle.nil?
    def huddle_eligible? = !!@huddle_eligible
    def new_participant? = !!@new_participant

    def cfg(*keys, default: nil)
      value = keys.reduce(@config) { |node, key| node.respond_to?(:[]) ? node[key] : nil }
      value.nil? ? default : value
    end

    def flag?(section, key = :enabled, default: true)
      value = cfg(section, key)
      value.nil? ? default : !!value
    end

    def chatter_enabled?
      flag?(:chatter) && setting.slack_drop_chatter_enabled?
    end

    def reactions_enabled?
      flag?(:reactions) && setting.slack_drop_reactions_enabled?
    end

    def status_enabled?
      flag?(:status) && setting.slack_drop_status_enabled?
    end

    def cooldown_passed?(last_time, seconds)
      seconds = seconds.to_i
      return true if seconds <= 0 || last_time.nil?

      last_time <= now - seconds
    end

    def reaction_cooldown_passed?
      cooldown_passed?(setting.slack_drop_last_reaction_at, cfg(:reactions, :cooldown_seconds))
    end

    def chatter_cooldown_passed?
      cooldown_passed?(setting.slack_drop_last_chatter_at, cfg(:chatter, :cooldown_seconds))
    end

    def chatter_min_gap_passed?
      cooldown_passed?(setting.slack_drop_last_drop_at, cfg(:chatter, :min_gap_after_drop_seconds))
    end

    def budget_enabled?
      DropBudget.budget_enabled?(setting)
    end

    def budget_balance
      DropBudget.balance(setting)
    end

    def broke?
      budget_enabled? && budget_balance < SlackDrop::COINS
    end

    def low_balance?
      return false unless budget_enabled?

      threshold = cfg(:low_balance_chatter, :threshold_coins).to_i
      balance = budget_balance
      threshold.positive? && balance >= SlackDrop::COINS && balance <= threshold
    end

    def can_afford_drop?
      !broke?
    end

    def can_drop?
      return false unless flag?(:drops)
      return false unless daily_remaining.positive?
      return false if recent_unclaimed_drop?
      return false unless cooldown_passed?(setting.slack_drop_last_drop_at, cfg(:drops, :cooldown_seconds))
      return false unless can_afford_drop?

      true
    end

    def high_hype?
      threshold = cfg(:high_hype, :score).to_i
      (threshold.positive? && score >= threshold) ||
        (message_kind == :hype && level == :active)
    end

    def daily_remaining
      limit = cfg(:drops, :daily_limit).to_i
      count = setting.slack_drop_daily_count_on == now.to_date ? setting.slack_drop_daily_count.to_i : 0
      [ limit - count, 0 ].max
    end

    def drop_chance
      base = cfg(:drops, :base_chance).to_f
      chat = score.to_f * cfg(:drops, :chat_chance_per_signal).to_f
      bot = level_index * cfg(:drops, :bot_activity_chance_per_signal).to_f
      [ base + chat + bot, cfg(:drops, :max_chance).to_f ].min
    end

    def huddle_drop_chance
      cfg(:drops, :huddle_chance, default: 1.0).to_f
    end

    def level_index
      { quiet: 0, warming: 1, active: 2 }.fetch(level, 0)
    end

    def recent_unclaimed_drop?
      block = cfg(:drops, :unclaimed_block_seconds).to_i
      return false if block <= 0

      SlackDrop.where(claimed_at: nil).where("created_at > ?", now - block).exists?
    end

    def roll?(chance)
      chance = chance.to_f
      chance > 0 && @rng.rand < chance
    end

    def sample(pool)
      Array(pool).sample(random: @rng)
    end

    def mention
      user = event && event["user"]
      user.present? ? "<@#{user}>" : nil
    end

    def reply_ts
      return nil unless event

      event["thread_ts"].presence || event["ts"]
    end
  end
end
