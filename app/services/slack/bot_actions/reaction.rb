# frozen_string_literal: true

module Slack
  module BotActions
    class Reaction < Slack::BotAction
      def self.priority = 20

      def call(context)
        return nil unless context.reactions_enabled?
        return nil unless %i[begging hype status_question].include?(context.message_kind)
        return nil unless context.reaction_cooldown_passed?

        chance = context.cfg(:reactions, :"chance_#{context.level}").to_f
        return nil unless context.roll?(chance)

        emoji = context.sample(context.cfg(:reactions, context.message_kind))
        return nil if emoji.blank?

        Slack::DropAction.new(kind: :reaction, category: context.message_kind.to_s, reaction: emoji)
      end
    end
  end
end
