# frozen_string_literal: true

require "test_helper"

class ContextHelpTest < ActionDispatch::IntegrationTest
  test "every topic has a label, summary and detail" do
    HelpTopic::TOPICS.each do |topic, fields|
      %w[label summary detail].each do |field|
        assert fields.fetch(field).present?, "#{topic} needs a #{field}"
      end
    end
    MapParty.emotes.each { |emote| assert HelpTopic::TOPICS.key?(emote[:name]) }
  end

  test "a help link opens a readable topic when no guide has been assigned" do
    sign_in_as(create_user)

    get help_topic_path("streak")
    assert_response :success
    assert_select "h1", text: "Day streak"
    assert_select ".help-topic", text: /daily Hackatime threshold/

    get help_topic_path("unknown")
    assert_response :not_found
  end

  test "topic pages link back to the relevant feature" do
    sign_in_as(create_user)

    { "coins" => coins_path, "streak" => overview_path, "weather" => overview_path,
      "settings" => settings_path, "projects" => projects_path, "inventory" => inventory_path }.each do |topic, path|
      get help_topic_path(topic)
      assert_response :success
      assert_select ".help-topic a[href=?]", path
    end
  end

  test "participants see built-in contextual explanations" do
    user = create_user
    user.update!(streak_days: 3)
    sign_in_as(user)

    get overview_path
    assert_response :success
    assert_select "[data-help='coins'] .context-help__tip", text: "Spend coins in the Voyage shop."
    assert_select "[data-help='streak'] .context-help__tip", text: /consecutive days/
    assert_select "[data-weather-chip][data-help='weather'] .context-help__tip", text: /weather on Treasure Island/
    assert_select "#balance-popover .balance-popover__rule", text: /balance shows what you can spend/
  end

  test "topic pages offer a path to the guides index" do
    get help_topic_path("coins")
    assert_response :success
    assert_select "a[href=?]", docs_path, text: "All guides"
  end

  test "map reactions, search and level have explanations" do
    sign_in_as(create_user(username: "maker"))
    get overview_path
    assert_response :success
    MapParty.emotes.each do |emote|
      assert_select "button[data-help=?] .context-help__tip", emote[:name], count: 1
    end
    assert_select "button[data-help='map_chat'] .context-help__tip", count: 1
    assert_select "button[data-help='search'] .context-help__tip", count: 1
    assert_select "details summary[data-help='level'] [role='meter']", count: 1
  end

  test "profile and feature pages offer contextual help" do
    sign_in_as(create_user(username: "maker"))
    get profile_path("maker")
    assert_response :success
    assert_select "#guestbook summary[data-help='guestbook']", count: 1
    assert_select "summary[data-help='referral']", count: 1

    { projects_path => "projects", inventory_path => "inventory", shop_path => "shop", feed_path => "feed" }.each do |path, topic|
      get path
      assert_response :success
      assert_select "summary[data-help=?]", topic, count: 1
    end
  end
end
