# frozen_string_literal: true

module Slack
  module BotActions
    class HighHypeChatter < Slack::BotAction
      def self.priority = 14

      def call(context)
        return nil if context.huddle?
        return nil unless context.high_hype?
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:high_hype_chatter)
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:high_hype_chatter, :"chance_#{context.level}").to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "hype_high")
      end
    end
  end
end
