# frozen_string_literal: true

require "json"

module HelpTopic
  TOPICS = JSON.parse(Rails.root.join("config/help_topics.json").read, freeze: true)
end
