# frozen_string_literal: true

module Slack
  # Runs a chosen Slack::DropAction: queues Slack calls or creates a funded drop.
  class ActionDispatch
    def self.dispatch(action, channel:, thread_ts: nil, event: nil, huddle: nil, rng_parts: [])
      return if action.nil? || action.none?

      new(action, channel: channel, thread_ts: thread_ts, event: event, huddle: huddle, rng_parts: rng_parts).dispatch
    end

    def initialize(action, channel:, thread_ts:, event:, huddle:, rng_parts:)
      @action = action
      @channel = channel
      @thread_ts = thread_ts
      @event = event
      @huddle = huddle
      @rng_parts = rng_parts
    end

    def dispatch
      case action.kind
      when :reaction then react
      when :chatter then chatter
      when :drop then drop
      end
    end

    private

    attr_reader :action, :channel, :thread_ts, :event, :huddle, :rng_parts

    def react
      return if event.nil? || action.reaction.blank?

      SlackReactionJob.perform_later(channel: channel, ts: event["ts"], emoji: action.reaction)
    end

    def chatter
      rng = DropRng.for("chatter", *rng_parts, action.category)
      text = action.text.presence || SlackDrop.chatter_line(
        action.category, coins: SlackDrop::COINS, user: mention, rng: rng
      )
      target_thread = action.reply_in_thread? && event ? (event["thread_ts"].presence || event["ts"]) : thread_ts
      SlackChatterJob.perform_later(channel: channel, thread_ts: target_thread, text: text)
    end

    def drop
      if huddle
        SlackDrop.drop_in_huddle!(huddle)
      else
        SlackDrop.drop_for_messages!
      end
    end

    def mention
      user = event && event["user"]
      user.present? ? "<@#{user}>" : nil
    end
  end
end
