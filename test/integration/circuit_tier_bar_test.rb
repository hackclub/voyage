# frozen_string_literal: true

require "test_helper"

# Ways the bar could mislead: counting a member who left, rounding up past a tier, or naming a next tier above 100h.
class CircuitTierBarTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.utc(2026, 12, 16, 12)
    @ada = connected_user(name: "Ada", username: "ada")
    @bex = connected_user(name: "Bex", username: "bex")
    @cy = connected_user(name: "Cy", username: "cy")
    @circuit = create_circuit(@ada, @bex, @cy)
    @week = @circuit.current_week!
  end

  test "the ring shows logged hours toward the next payout tier" do
    @week.members.find_by(user: @ada).update!(logged_seconds: 30.hours, refreshed_at: Time.current)
    @week.members.find_by(user: @bex).update!(logged_seconds: 19.hours + 59.minutes, refreshed_at: Time.current)
    @week.members.find_by(user: @cy).update!(logged_seconds: 40.hours, refreshed_at: Time.current)
    @circuit.leave!(@cy)

    sign_in_as @ada
    get overview_path(book: "circuit")

    assert_select ".circuit-tiers" do
      assert_select ".circuit-tiers__label", text: "49.98h logged · 50h approved = 6 coins each"
      assert_select ".circuit-tiers__fill[style*='width: 49.98']"
      assert_select ".circuit-tiers__tick", text: "50h"
      assert_select ".circuit-tiers__tick", text: "100h"
    end
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/circuit_tier_bar.html"), response.body)
  end

  test "past 100h the bar is full and names the top payout" do
    @week.members.find_by(user: @ada).update!(logged_seconds: 70.hours, refreshed_at: Time.current)
    @week.members.find_by(user: @bex).update!(logged_seconds: 50.hours, refreshed_at: Time.current)

    sign_in_as @ada
    get overview_path(book: "circuit")

    assert_select ".circuit-tiers__label", text: "120h logged · 10 coins each at 100h approved"
    assert_select ".circuit-tiers__fill[style*='width: 100']"
  end
end
