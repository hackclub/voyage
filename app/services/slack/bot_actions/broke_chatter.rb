# frozen_string_literal: true

module Slack
  module BotActions
    class BrokeChatter < Slack::BotAction
      def self.priority = 12

      def call(context)
        return nil unless context.broke?
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:broke_chatter)
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:broke_chatter, :"chance_#{context.level}").to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "broke")
      end
    end
  end
end
