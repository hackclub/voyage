# frozen_string_literal: true

Rails.application.config.slack_drops = begin
  path = Rails.root.join("config/slack/behavior.yml")
  raw = path.exist? ? YAML.safe_load_file(path, aliases: false) : {}
  raw = {} unless raw.is_a?(Hash)
  ActiveSupport::OrderedOptions.new.update(raw.deep_symbolize_keys)
end

Rails.application.config.to_prepare do
  Slack::BotAction.reset! if defined?(Slack::BotAction)
end
