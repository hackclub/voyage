# frozen_string_literal: true

module Slack
  # Turns channel activity into bot decisions. Activity decays over time, and each signal compounds
  # the chance of a drop. Registered Slack::BotAction classes choose what actually happens.
  class DropBehavior
    def initialize(config: Rails.application.config.slack_drops, now: Time.current, random: nil)
      @config = config
      @now = now
      @random = random
    end

    def record_message!(event:, text:, message_kind: :normal)
      return DropAction.none unless enabled?

      setting = Setting.current
      setting.with_lock do
        DropBudget.apply_daily_allowance!(setting, now: @now)
        decay!(setting)
        participant = new_participant?(event["user"])
        bump!(setting, cfg(:activity, :message_points).to_i)
        bump!(setting, cfg(:activity, :unique_user_points).to_i) if participant
        bump!(setting, cfg(:activity, :begging_points).to_i) if message_kind == :begging
        bump!(setting, cfg(:activity, :hype_points).to_i) if message_kind == :hype
        reset_daily!(setting)

        action = choose_action(
          setting: setting, event: event, text: text, message_kind: message_kind,
          huddle: nil, huddle_eligible: false, new_participant: participant,
          seed: [ :message, event["channel"], event["ts"], event["user"], message_kind ]
        )
        apply_action!(setting, action) unless action.kind == :drop
        setting.save! if setting.changed?
        action
      end
    end

    def record_huddle!(huddle, eligible: true)
      return DropAction.none unless enabled?

      setting = Setting.current
      setting.with_lock do
        DropBudget.apply_daily_allowance!(setting, now: @now)
        decay!(setting)
        reset_daily!(setting)

        action = choose_action(
          setting: setting, event: { "channel" => huddle.channel_id }, text: "",
          message_kind: :normal, huddle: huddle, huddle_eligible: eligible, new_participant: false,
          seed: [ :huddle, huddle.id, huddle.room_id, huddle.next_drop_at&.to_f, @now.to_f ]
        )
        apply_action!(setting, action) unless action.kind == :drop
        setting.save! if setting.changed?
        action
      end
    end

    # Drops are only counted once SlackDrop actually reserved the coins and created the row.
    def confirm_dispatch!(action, result)
      return unless action&.kind == :drop
      return if result.nil? || result == :budget_empty || result == false

      setting = Setting.current
      setting.with_lock do
        apply_action!(setting, action)
        setting.save! if setting.changed?
      end
    end

    def score_for(setting = Setting.current)
      decayed_score(setting, @now)
    end

    def level_for(setting = Setting.current)
      level_for_score(score_for(setting))
    end

    def daily_limit
      cfg(:drops, :daily_limit).to_i
    end

    def daily_remaining(setting = Setting.current)
      today = @now.to_date
      count = setting.slack_drop_daily_count_on == today ? setting.slack_drop_daily_count.to_i : 0
      [ daily_limit - count, 0 ].max
    end

    private

    def enabled?
      config_flag(:enabled, default: true) && SlackDrop.enabled?
    end

    def choose_action(setting:, event:, text:, message_kind:, huddle:, huddle_eligible:, new_participant:, seed:)
      score = decayed_score(setting, @now)
      context = BehaviorContext.new(
        config: @config, setting: setting, now: @now, event: event, text: text,
        message_kind: message_kind, huddle: huddle, huddle_eligible: huddle_eligible,
        score: score, level: level_for_score(score), new_participant: new_participant,
        rng: @random || DropRng.for("drop-behavior", *seed)
      )
      BotAction.pick(context)
    end

    def apply_action!(setting, action)
      return if action.none?

      bump!(setting, cfg(:activity, :bot_action_points).to_i)
      case action.kind
      when :reaction
        setting.slack_drop_last_reaction_at = @now
      when :chatter
        setting.slack_drop_last_chatter_at = @now
      when :drop
        setting.slack_drop_last_drop_at = @now
        setting.slack_drop_daily_count = setting.slack_drop_daily_count.to_i + 1
        setting.slack_drop_daily_count_on = @now.to_date
      end
    end

    def decay!(setting)
      setting.slack_drop_activity_score = decayed_score(setting, @now)
      setting.slack_drop_last_signal_at = @now
    end

    def decayed_score(setting, now)
      score = setting.slack_drop_activity_score.to_i
      last = setting.slack_drop_last_signal_at
      return score if last.nil?

      elapsed = [ (now - last).to_i, 0 ].max
      decay = cfg(:activity, :decay_seconds).to_i
      return 0 if decay <= 0
      return score if elapsed <= 0

      drop = (score * (elapsed.to_f / decay)).floor
      [ score - drop, 0 ].max
    end

    def bump!(setting, points)
      return if points <= 0

      max = cfg(:activity, :max_score).to_i
      setting.slack_drop_activity_score = [ setting.slack_drop_activity_score.to_i + points, max ].min
    end

    def level_for_score(score)
      return :active if score >= cfg(:activity, :active_score).to_i
      return :warming if score >= cfg(:activity, :warming_score).to_i

      :quiet
    end

    def new_participant?(user)
      return false if user.blank?

      key = "slack_drops/seen/#{@now.to_date}/#{user}"
      !!Rails.cache.write(key, true, expires_in: 12.hours, unless_exist: true)
    end

    def reset_daily!(setting)
      today = @now.to_date
      return if setting.slack_drop_daily_count_on == today

      setting.slack_drop_daily_count = 0
      setting.slack_drop_daily_count_on = today
    end

    def config_flag(*keys, default:)
      value = cfg(*keys)
      value.nil? ? default : !!value
    end

    def cfg(*keys)
      keys.reduce(@config) do |node, key|
        break nil unless node.respond_to?(:[])

        node[key]
      end
    end
  end
end
