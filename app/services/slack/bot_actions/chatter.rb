# frozen_string_literal: true

module Slack
  module BotActions
    class Chatter < Slack::BotAction
      def self.priority = 50

      def call(context)
        return nil unless context.chatter_enabled?
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:chatter, :"chance_#{context.level}").to_f
        chance += context.cfg(:chatter, :huddle_bonus).to_f if context.huddle?
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: pick_category(context))
      end

      private

      def pick_category(context)
        case context.message_kind
        when :begging then "begging"
        when :status_question then "tease"
        when :hype then "hype"
        else context.sample(context.cfg(:chatter, :categories, default: %w[ambient tease hype]))
        end
      end
    end
  end
end
