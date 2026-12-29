# frozen_string_literal: true

module Slack
  module BotActions
    class Drop < Slack::BotAction
      def self.priority = 10

      def call(context)
        return nil unless context.can_drop?

        if context.huddle?
          return nil unless context.huddle_eligible?
          return nil unless context.roll?(context.huddle_drop_chance)

          return Slack::DropAction.new(kind: :drop, category: "huddle")
        end

        return nil unless context.roll?(context.drop_chance)

        Slack::DropAction.new(kind: :drop, category: "messages")
      end
    end
  end
end
