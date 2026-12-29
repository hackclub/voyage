# frozen_string_literal: true

module Slack
  module BotActions
    class Greeting < Slack::BotAction
      def self.priority = 30

      def call(context)
        return nil unless context.message_kind == :normal
        return nil unless context.new_participant?
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:greetings)
        return nil unless context.chatter_cooldown_passed?

        chance = context.cfg(:greetings, :chance).to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "greeting")
      end
    end
  end
end
