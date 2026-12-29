# frozen_string_literal: true

module Slack
  module BotActions
    class LowBalanceChatter < Slack::BotAction
      def self.priority = 13

      def call(context)
        return nil unless context.low_balance?
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:low_balance_chatter)
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:low_balance_chatter, :"chance_#{context.level}").to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "low_coins")
      end
    end
  end
end
