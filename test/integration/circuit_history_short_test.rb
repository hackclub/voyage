# frozen_string_literal: true

require "test_helper"

# Ways the history could misname who missed: naming members who logged their hours, naming someone who
# left mid-week, or naming anyone on a week that was completed.
class CircuitHistoryShortTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.utc(2026, 12, 16, 12)
    @ada = connected_user(name: "Ada", username: "ada")
    @bex = connected_user(name: "Bex", username: "bex")
    @cy = connected_user(name: "Cy", username: "cy")
    @dee = connected_user(name: "Dee", username: "dee")
    @circuit = create_circuit(@ada, @bex, @cy)
    @circuit.current_week!

    missed = @circuit.weeks.create!(starts_on: Date.new(2026, 12, 7), status: :missed)
    missed.members.create!(user: @ada, logged_seconds: 18_000, logged_at: Time.current)
    missed.members.create!(user: @bex, logged_seconds: 3_600)
    missed.members.create!(user: @cy, logged_seconds: 0)
    missed.members.create!(user: @dee, logged_seconds: 0, left_at: Time.current)

    completed = @circuit.weeks.create!(starts_on: Date.new(2026, 11, 30), status: :completed)
    [ @ada, @bex, @cy ].each do |user|
      completed.members.create!(user: user, logged_seconds: 18_000, logged_at: Time.current, approved_at: Time.current)
    end
  end

  test "a missed week names the members who were short, and a completed week names nobody" do
    sign_in_as @ada
    get overview_path(book: "circuit")

    assert_select "[data-testid=circuit-week-missed]", count: 1, text: "Missed: @bex and @cy"
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/circuit_history_short.html"), response.body)
  end
end
