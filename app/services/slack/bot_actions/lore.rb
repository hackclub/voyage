# frozen_string_literal: true

module Slack
  module BotActions
    class Lore < Slack::BotAction
      def self.priority = 40

      def call(context)
        return nil if context.huddle?
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:lore)
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:lore, :"chance_#{context.level}").to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "lore")
      end
    end
  end
end
