# frozen_string_literal: true

module Slack
  # Extend the bot by adding a subclass under app/services/slack/bot_actions.
  # Override #call(context) and return a Slack::DropAction (or nil to pass).
  # Lower priority values are tried first.
  class BotAction
    class << self
      def inherited(subclass)
        super
        registry << subclass unless registry.include?(subclass)
      end

      def registry
        @registry ||= []
      end

      def priority = 100

      def pick(context)
        load_actions!
        registry.sort_by(&:priority).each do |klass|
          action = klass.new.call(context)
          return action if action && !action.none?
        end
        DropAction.none
      end

      def reset!
        @registry = []
        @loaded = false
      end

      def load_actions!
        return if @loaded

        @loaded = true
        dir = Rails.root.join("app/services/slack/bot_actions")
        Rails.autoloaders.main.eager_load_dir(dir) if dir.exist?
      end
    end

    def call(context) = nil
  end
end
