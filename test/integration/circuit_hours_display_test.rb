# frozen_string_literal: true

require "test_helper"

# Ways the hours line could mislead: seconds just under the threshold rounding up to it while the member is
# still short, or exact threshold seconds shown as less.
class CircuitHoursDisplayTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.utc(2026, 12, 16, 12)
    @ada = connected_user(name: "Ada", username: "ada")
    @bex = connected_user(name: "Bex", username: "bex")
    @cy = connected_user(name: "Cy", username: "cy")
    @week = create_circuit(@ada, @bex, @cy).current_week!
    @threshold = Setting.current.circuit_threshold_seconds
    @week.members.find_by(user: @bex).update!(logged_seconds: @threshold - 60, refreshed_at: Time.current)
    @week.members.find_by(user: @cy).update!(logged_seconds: @threshold, logged_at: Time.current, refreshed_at: Time.current)
  end

  test "a member a minute short never shows the full threshold" do
    sign_in_as @ada
    get overview_path(book: "circuit")

    threshold = Setting.current.circuit_threshold_hours
    assert_select ".circuit-members__row[data-member='bex']", text: /#{Regexp.escape("#{(threshold - 0.02).round(2)}h of #{threshold}h")}/
    assert_select ".circuit-members__row[data-member='cy']", text: /#{Regexp.escape("#{threshold}h of #{threshold}h")}/
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/circuit_hours_display.html"), response.body)
  end
end
