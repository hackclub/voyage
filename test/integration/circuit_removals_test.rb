# frozen_string_literal: true

require "test_helper"

# Ways a removal could go wrong: removing someone who logged hours in either of the last two weeks, someone with
# only one ended week on record, yourself, or from outside the circuit; showing the button on the wrong rows;
# removing without telling the member; or leaving the circuit in a running week with too few people.
class CircuitRemovalsTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.utc(2026, 12, 16, 12)
    @ada = connected_user(name: "Ada", username: "ada")
    @bex = connected_user(name: "Bex", username: "bex")
    @cy = connected_user(name: "Cy", username: "cy")
    @circuit = create_circuit(@ada, @bex, @cy)
    @circuit.current_week!
    monday = CircuitWeek.current_starts_on
    { 14 => { @ada => 18_000, @bex => 0, @cy => 0 }, 7 => { @ada => 18_000, @bex => 0, @cy => 60 } }.each do |days, logged|
      week = @circuit.weeks.create!(starts_on: monday - days, status: :missed)
      logged.each { |user, seconds| week.members.create!(user: user, logged_seconds: seconds) }
    end
  end

  test "only a member with no hours in both of the last two weeks gets the button" do
    sign_in_as @ada
    get overview_path(book: "circuit")

    assert_select ".circuit-members__row[data-member='bex'] form[action='#{circuit_removals_path}'] button[title='Remove an inactive member from the circuit']", text: "Bon voyage"
    assert_select ".circuit-members__row[data-member='cy'] form[action='#{circuit_removals_path}']", count: 0
    assert_select ".circuit-members__row[data-member='ada'] form[action='#{circuit_removals_path}']", count: 0
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/circuit_bon_voyage_members.html"), response.body)
  end

  test "a member removes an inactive member, who is told about it" do
    sign_in_as @ada
    post circuit_removals_path, params: { user_id: @bex.id }

    assert_equal "Removed @bex from The Night Shift.", flash[:notice]
    assert_nil @bex.reload.circuit
    assert_equal [ @ada, @cy ].map(&:id).sort, @circuit.reload.members.map(&:id).sort
    assert_nil @circuit.current_week.members.counted.find_by(user: @bex)
    note = @bex.notifications.circuit.sole
    assert_equal "@ada removed you from The Night Shift", note.title
    assert_equal circuit_path, note.path
  end

  test "removal is refused for active members, yourself, outsiders and members with one empty week" do
    sign_in_as @ada
    [ @cy, @ada ].each do |user|
      post circuit_removals_path, params: { user_id: user.id }
      assert_equal "You can't remove that member.", flash[:alert]
    end

    newcomer = connected_user(name: "Dee", username: "dee")
    @circuit.admit!(newcomer)
    @circuit.weeks.find_by(starts_on: CircuitWeek.current_starts_on - 7).members.create!(user: newcomer, logged_seconds: 0)
    post circuit_removals_path, params: { user_id: newcomer.id }
    assert_equal "You can't remove that member.", flash[:alert]

    outsider = connected_user(name: "Eve", username: "eve")
    sign_in_as outsider
    post circuit_removals_path, params: { user_id: @bex.id }
    assert_equal "You can't remove that member.", flash[:alert]

    assert_equal 4, @circuit.reload.members.count
    assert_equal 0, Notification.circuit.where("title LIKE ?", "%removed you%").count
  end

  test "a member who logs hours this week is no longer removable" do
    @circuit.current_week.members.find_by(user: @bex).update!(logged_seconds: 600, refreshed_at: Time.current)
    sign_in_as @ada

    get overview_path(book: "circuit")
    assert_select ".circuit-members__row[data-member='bex'] form[action='#{circuit_removals_path}']", count: 0

    post circuit_removals_path, params: { user_id: @bex.id }
    assert_equal "You can't remove that member.", flash[:alert]
    assert_equal @circuit, @bex.reload.circuit
  end

  test "removing one of two members puts the circuit back to forming" do
    @circuit.leave!(@cy)
    sign_in_as @ada
    post circuit_removals_path, params: { user_id: @bex.id }

    assert @circuit.reload.forming?
    assert_nil @circuit.current_week
  end
end
