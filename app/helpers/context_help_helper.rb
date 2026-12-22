# frozen_string_literal: true

module ContextHelpHelper
  def help_summary(topic) = HelpTopic::TOPICS.fetch(topic).fetch("summary")

  def help_detail(topic) = HelpTopic::TOPICS.fetch(topic).fetch("detail")

  def help_tip(topic)
    tag.span(help_summary(topic), class: "context-help__tip", aria: { hidden: true })
  end

  def help_guide_path(topic) = help_topic_path(topic)

  def help_disclosure(topic, label:)
    tag.details(class: "help-disclosure") do
      safe_join([
        tag.summary(aria: { label: label }, data: { help: topic }) do
          safe_join([ render(Ui::IconComponent.new(:info)), help_tip(topic) ])
        end,
        tag.div(class: "plate chrome-help__panel") do
          safe_join([ tag.p(help_detail(topic)), link_to("More about #{HelpTopic::TOPICS.fetch(topic).fetch('label').downcase}",
                                                        help_guide_path(topic), class: "link") ])
        end
      ])
    end
  end

  def help_action(topic)
    return unless signed_in?

    destination = {
      "coins" => [ "Coin history", :coins_path ],
      "streak" => [ "Open map", :overview_path ],
      "gems" => [ "Inventory", :inventory_path ],
      "shells" => [ "Open map", :overview_path ],
      "map" => [ "Open map", :overview_path ],
      "weather" => [ "Open map", :overview_path ],
      "projects" => [ "Projects", :projects_path ],
      "shop" => [ "Shop", :shop_path ],
      "inventory" => [ "Inventory", :inventory_path ],
      "feed" => [ "Feed", :feed_path ],
      "guides" => [ "Guides", :docs_path ],
      "settings" => [ "Settings", :settings_path ],
      "notifications" => [ "Notifications", :notifications_path ]
    }[topic]
    link_to destination.first, public_send(destination.last), class: "link" if destination
  end
end
