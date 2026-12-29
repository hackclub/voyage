# frozen_string_literal: true

module Slack
  module BotActions
    class HuddleChatter < Slack::BotAction
      def self.priority = 45

      def call(context)
        return nil unless context.huddle?
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:huddle_chatter)
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:huddle_chatter, :"chance_#{context.level}").to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "huddle")
      end
    end
  end
end
