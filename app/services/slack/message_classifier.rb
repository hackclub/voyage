# frozen_string_literal: true

module Slack
  class MessageClassifier
    def initialize(config: Rails.application.config.slack_drops)
      @config = config
    end

    def classify(text)
      s = text.to_s.downcase
      return :status_question if match?(:status_question, s)
      return :begging if match?(:begging, s)
      return :hype if match?(:hype, s)

      :normal
    end

    private

    def match?(key, text)
      patterns(key).any? { |pattern| pattern.match?(text) }
    end

    def patterns(key)
      Array(@config.dig(:patterns, key)).filter_map do |pattern|
        Regexp.new(pattern, Regexp::IGNORECASE)
      rescue RegexpError
        nil
      end
    end
  end
end
