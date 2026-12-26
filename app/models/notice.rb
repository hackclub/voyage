# frozen_string_literal: true

module Notice
  # `key` is stored in users.muted_notices, so renaming one needs a migration.
  Category = Data.define(:key, :name, :optional) do
    def initialize(key:, name:, optional: false) = super
  end

  CATALOGUE = [
    Category.new(key: "welcome", name: "Welcome"),
    Category.new(key: "verdict", name: "Reviews"),
    Category.new(key: "grant", name: "Admin grants"),
    Category.new(key: "streak", name: "Streaks", optional: true),
    Category.new(key: "shop", name: "Shop orders"),
    Category.new(key: "campaign", name: "Campaigns"),
    Category.new(key: "campaign_step", name: "Campaign steps", optional: true),
    Category.new(key: "reviewer", name: "Reviewer messages"),
    Category.new(key: "staff", name: "Messages from staff"),
    Category.new(key: "mention", name: "Mentions", optional: true),
    Category.new(key: "circuit", name: "Circuits", optional: true),
    Category.new(key: "circuit_nudge", name: "Circuit nudges", optional: true),
    Category.new(key: "reminder", name: "Reminders", optional: true)
  ].freeze

  KEYS = CATALOGUE.map(&:key).freeze
  OPTIONAL = CATALOGUE.select(&:optional).freeze
  OPTIONAL_KEYS = OPTIONAL.map(&:key).freeze
  BY_KEY = CATALOGUE.index_by(&:key).freeze

  def self.find(key) = BY_KEY[key.to_s]

  Sender = Data.define(:username, :icon_path)
  CECIL = Sender.new(username: "Cecil", icon_path: "/portraits/cecil.png")
  ANNIE = Sender.new(username: "Annie", icon_path: "/portraits/annie.png")

  SENDER_BY_CATEGORY = {
    "shop" => ANNIE, "grant" => ANNIE,
    "welcome" => CECIL, "verdict" => CECIL, "streak" => CECIL,
    "campaign" => CECIL, "campaign_step" => CECIL, "circuit" => CECIL, "circuit_nudge" => CECIL, "reminder" => CECIL,
    "reviewer" => CECIL, "mention" => CECIL
  }.freeze
  SENDER_BY_TEMPLATE = { "win_back_coins_unspent" => ANNIE, "staff_message" => CECIL }.freeze
  # Removed coins and account restrictions read as coming from staff, so they keep the app's own name.
  FROM_THE_APP = %w[reverted hours_corrected].freeze

  def self.sender_for(category, template)
    return nil unless Rails.application.config.slack.npc_senders
    return nil if FROM_THE_APP.include?(template.to_s)

    SENDER_BY_TEMPLATE[template.to_s] || SENDER_BY_CATEGORY[category.to_s]
  end

  # Checked before enqueueing, not inside the job, so a muted notice never even reaches the queue.
  def self.wanted?(user, category)
    return false if user.blank?
    return false if user.muted_notices.include?(category.to_s)

    KEYS.include?(category.to_s)
  end

  # Renders app/views/notices/<template>.slack_message.slocks with `locals`, then the shared footer linking to `path`.
  def self.deliver(user:, category:, template:, path:, link_label: nil, **locals)
    return false unless wanted?(user, category)
    raise ArgumentError, "a notice needs a link back" if path.blank?

    blocks = Slack::Blocks.render("notices/#{template}", user: user, **locals) +
             Slack::Blocks.render("notices/footer", path: path, category: find(category),
                                                    link_label: link_label || "Open it in #{Keep::NAME}")
    sender = sender_for(category, template)
    SlackDmJob.perform_later(user_id: user.id, category: category.to_s,
                             text: Slack::Blocks.fallback(blocks), blocks: blocks,
                             username: sender&.username,
                             icon_url: sender && ApplicationController.helpers.slack_url(sender.icon_path))
    true
  end
end
