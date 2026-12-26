# frozen_string_literal: true

require "test_helper"

# Ways the clicker could be cheated: claiming more clicks than a person could make, being paid
# passive income for longer than the offline cap, buying what the bank can't cover, buying an
# upgrade before it unlocks, or prestiging for nothing.
class TbhTest < ActionDispatch::IntegrationTest
  setup do
    @clicker = create_user(username: "clicker")
    sign_in_as(@clicker)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
  end

  test "clicks are capped to a human rate and passive income to the offline cap" do
    freeze_time
    post tbh_sync_path, params: { clicks: 10_000 }, as: :json
    assert_response :success
    game = @clicker.tbh_game
    assert_equal TbhGame::CLICK_SLACK, game.manual_clicks, "a first sync has no elapsed time to click in"

    travel 10.seconds do
      post tbh_sync_path, params: { clicks: 10_000 }, as: :json
      assert_equal TbhGame::CLICK_SLACK * 2 + 10 * TbhGame::CLICKS_PER_SECOND, game.reload.manual_clicks
    end

    game.update!(producers: { "pile" => 10 }, bank: 0)
    travel 3.days do
      post tbh_sync_path, params: { clicks: 0 }, as: :json
      assert_in_delta 10 * TbhGame::OFFLINE_CAP.to_i * TbhGame::AWAY_SHARE, game.reload.bank, 1
      assert_equal TbhGame::OFFLINE_CAP.to_i, response.parsed_body.dig("away", "seconds")
    end
  end

  test "heartbeats from any page keep full-rate income, and a longer gap pays the away share" do
    freeze_time
    game = @clicker.create_tbh_game!(producers: { "pile" => 10 }, synced_at: Time.current)

    travel 60.seconds
    post heartbeat_path, params: { path: "/projects" }
    assert_response :no_content
    assert_in_delta 600, game.reload.bank, 0.01

    travel 10.minutes
    post heartbeat_path, params: { path: "/projects" }
    assert_in_delta 600 + 6_000 * TbhGame::AWAY_SHARE, game.reload.bank, 0.01

    other = create_user(username: "noclicker")
    sign_in_as(other)
    post heartbeat_path, params: { path: "/projects" }
    assert_response :no_content
    assert_nil other.reload.tbh_game, "a heartbeat doesn't start a game"
  end

  test "the shop shows the first eight producers and two past the furthest one owned" do
    game = @clicker.create_tbh_game!(synced_at: Time.current)
    assert_equal Tbh::PRODUCERS.first(8), Tbh::PRODUCERS.select { |p| game.shown?(p) }

    game.update!(producers: { "universe" => 1 })
    get overview_path
    assert_select ".tbh-shop__row[data-producer=timeline]:not([hidden])"
    assert_select ".tbh-shop__row[data-producer=dream][hidden]"
    File.write(Rails.root.join("tmp/screenshots/tbh-shop-producers.html"), response.body)
    post tbh_sync_path, params: { clicks: 0 }, as: :json
    assert response.parsed_body.dig("state", "producers", "multiverse", "shown")
    assert_not response.parsed_body.dig("state", "producers", "dream", "shown")
  end

  test "the shop sells only what the bank covers and what has unlocked" do
    game = @clicker.create_tbh_game!(bank: 20, synced_at: Time.current)

    post tbh_buy_path, params: { producer: "plush", amount: 10 }, as: :json
    assert_response :unprocessable_content
    assert_equal 0, game.reload.owned("plush")

    post tbh_buy_path, params: { producer: "plush" }, as: :json
    assert_response :success
    assert_equal 1, game.reload.owned("plush")
    assert_in_delta 5, game.bank, 0.01
    assert_equal "available", response.parsed_body.dig("state", "upgrades", "plush_1")
    assert_equal 18, response.parsed_body.dig("state", "producers", "plush", "cost")

    post tbh_buy_path, params: { upgrade: "plush_1" }, as: :json
    assert_response :unprocessable_content, "150 tbhs is more than the bank holds"

    game.update!(bank: 1_000)
    post tbh_buy_path, params: { upgrade: "pile_1" }, as: :json
    assert_response :unprocessable_content, "no pile is owned yet"
    post tbh_buy_path, params: { upgrade: "plush_1" }, as: :json
    assert_response :success
    assert_equal [ "plush_1" ], game.reload.upgrades
    assert_in_delta 0.2, game.rate, 0.001
    assert_in_delta 0.2, response.parsed_body.dig("state", "producers", "plush", "gain"), 0.001
    assert_in_delta 1, response.parsed_body.dig("state", "producers", "pile", "gain"), 0.001, "a producer nobody owns still has a rate"
    game.update!(prestige: 1)
    post tbh_buy_path, params: { producer: "plush" }, as: :json
    gain = response.parsed_body.dig("state", "producers", "plush", "gain")
    assert_in_delta 0.22, gain, 0.001
    assert_in_delta 2 * gain, response.parsed_body.dig("state", "rate"), 0.001
    File.write(Rails.root.join("tmp/tbh-buy.json"), response.body)
  end

  test "prestige level n needs n to the fourth million lifetime tbhs and keeps the lifetime score" do
    freeze_time
    game = @clicker.create_tbh_game!(bank: 5, lifetime: 999_999, producers: { "plush" => 3 }, upgrades: [ "plush_1" ], synced_at: Time.current)
    post tbh_prestige_path, as: :json
    assert_response :unprocessable_content
    assert_equal 1, response.parsed_body.dig("state", "to_next_prestige")

    assert_equal 1, TbhGame.prestige_level(15_999_999)
    game.update!(lifetime: 16_000_000)
    post tbh_prestige_path, params: { leaderboard: true }, as: :json
    assert_response :success
    game.reload
    assert_equal 2, game.prestige
    assert_equal 0, game.bank
    assert_empty game.producers
    assert_empty game.upgrades
    assert_in_delta 1.2, game.click_power, 0.001
    assert_equal 65_000_000, response.parsed_body.dig("state", "to_next_prestige")
    board = response.parsed_body["leaderboard"]
    assert_equal 1, board["rank"]
    assert_equal "@clicker", board["rows"].first["name"]
    assert board["rows"].first["me"]

    get overview_path
    assert_select ".tbh-prestige__text", text: /resets your tbhs, producers and upgrades/
    assert_select "[data-tbh-target=toNextPrestige]", text: /\A65\.000 /
    File.write(Rails.root.join("tmp/screenshots/tbh-prestige-panel.html"), response.body)
  end

  test "with nothing to buy, the upgrade list names the nearest unlock, not the first one" do
    @clicker.create_tbh_game!(producers: { "plush" => 1 }, manual_clicks: 100, upgrades: %w[plush_1 click_1],
                              synced_at: Time.current)

    get overview_path
    assert_select "[data-tbh-target=noUpgrades]:not([hidden])",
                  text: "Own 1 tbh pile or click the tbh 500 times in total to unlock an upgrade."

    post tbh_sync_path, params: { clicks: 0 }, as: :json
    assert_equal "Own 1 tbh pile or click the tbh 500 times in total to unlock an upgrade.",
                 response.parsed_body.dig("state", "upgrade_hint")

    @clicker.tbh_game.update!(upgrades: Tbh::UPGRADES.map(&:key))
    get overview_path
    assert_select "[data-tbh-target=noUpgrades]", text: "You've bought every upgrade."
    File.write(Rails.root.join("tmp/screenshots/tbh-upgrade-hint.html"), response.body)
  end
end
