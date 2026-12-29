# frozen_string_literal: true

module Slack
  module BotActions
    class StatusReply < Slack::BotAction
      def self.priority = 35

      def call(context)
        return nil unless context.message_kind == :status_question
        return nil unless context.chatter_enabled?
        return nil unless context.flag?(:status_replies)
        return nil unless context.chatter_cooldown_passed?
        return nil unless context.chatter_min_gap_passed?

        chance = context.cfg(:status_replies, :chance).to_f
        return nil unless context.roll?(chance)

        Slack::DropAction.new(kind: :chatter, category: "status", reply_in_thread: true)
      end
    end
  end
end
