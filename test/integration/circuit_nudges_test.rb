# frozen_string_literal: true

require "test_helper"

# Ways a nudge could go wrong: sent twice in a day, sent to someone outside the circuit or to a member who left,
# sent to a member who already has the hours, shown as a button on the wrong rows, or delivered to someone who muted it.
class CircuitNudgesTest < ActionDispatch::IntegrationTest
  setup do
    # A Wednesday at noon UTC, so the next day is still inside the same circuit week.
    travel_to Time.utc(2026, 12, 16, 12)
    @ada = connected_user(name: "Ada", username: "ada")
    @bex = connected_user(name: "Bex", username: "bex")
    @cy = connected_user(name: "Cy", username: "cy")
    @circuit = create_circuit(@ada, @bex, @cy)
    @week = @circuit.current_week!
    @threshold = Setting.current.circuit_threshold_seconds
    @week.members.find_by(user: @bex).update!(logged_seconds: @threshold - 9000)
    @week.members.find_by(user: @cy).update!(logged_seconds: @threshold, logged_at: Time.current)
  end

  test "a nudge sends one notification, and a second one the same day is refused" do
    sign_in_as @ada
    post circuit_nudges_path, params: { recipient_id: @bex.id }
    assert_equal "Nudged @bex.", flash[:notice]

    note = @bex.notifications.nudge.sole
    assert_equal "@ada nudged you", note.title
    assert_equal "You need 2.5h more by Sunday.", note.body
    assert_equal circuit_path, note.path

    post circuit_nudges_path, params: { recipient_id: @bex.id }
    assert_equal "You already nudged @bex today. Try again tomorrow.", flash[:alert]
    assert_equal 1, @bex.notifications.nudge.count
    assert_equal 1, CircuitNudge.count

    travel_to Time.utc(2026, 12, 17, 0, 5)
    post circuit_nudges_path, params: { recipient_id: @bex.id }
    assert_equal 2, @bex.notifications.nudge.count

    save_artifact("circuit_nudge_notifications.json", @bex.notifications.nudge.as_json(only: %i[title body path]))
  end

  test "a nudge is refused for a member with the hours, a former member, an outsider and yourself" do
    outsider = connected_user(name: "Dee", username: "dee")
    sign_in_as @ada

    post circuit_nudges_path, params: { recipient_id: @cy.id }
    assert_equal "@cy has already logged their hours this week.", flash[:alert]

    [ outsider.id, @ada.id, 0 ].each do |id|
      post circuit_nudges_path, params: { recipient_id: id }
      assert_equal "You can't nudge that person right now.", flash[:alert]
    end

    @circuit.leave!(@bex)
    post circuit_nudges_path, params: { recipient_id: @bex.id }
    assert_equal "You can't nudge that person right now.", flash[:alert]

    sign_in_as outsider
    post circuit_nudges_path, params: { recipient_id: @bex.id }
    assert_equal "You can't nudge that person right now.", flash[:alert]

    assert_equal 0, CircuitNudge.count
    assert_equal 0, Notification.nudge.count
  end

  test "a recipient who muted nudges gets no notification, and the sender still can't repeat it that day" do
    sign_in_as @bex
    patch settings_path, params: { notification_kinds: [ "", *(Notification::MUTABLE_KINDS.keys - %w[nudge]) ] }
    assert_equal %w[nudge], @bex.reload.muted_notification_kinds

    sign_in_as @ada
    post circuit_nudges_path, params: { recipient_id: @bex.id }
    assert_equal "Nudged @bex.", flash[:notice]
    assert_equal 0, @bex.notifications.count
    assert_equal 1, CircuitNudge.count
  end

  test "the button shows only beside other members under the threshold, and as sent after a nudge" do
    sign_in_as @ada
    get overview_path(book: "circuit")
    assert_select ".circuit-members__row", count: 3
    assert_select ".circuit-members__row form[action='#{circuit_nudges_path}']", count: 1
    assert_select ".circuit-members__row[data-member='bex'] button:not([disabled])[title='Nudge @bex to complete their circuit hours']", text: "Nudge"
    assert_select ".circuit-members__row[data-member='cy'] button", count: 0
    assert_select ".circuit-members__row[data-member='ada'] button", count: 0

    post circuit_nudges_path, params: { recipient_id: @bex.id }
    follow_redirect!
    assert_select ".circuit-members__row[data-member='bex'] button[disabled]", text: "Nudge again in 12h 0m" do
      assert_select "time[datetime='2026-12-17T00:00:00Z']"
    end
    save_artifact("circuit_nudge_members.html", response.body)

    travel_to Time.utc(2026, 12, 17, 0, 5)
    get overview_path(book: "circuit")
    assert_select ".circuit-members__row[data-member='bex'] button:not([disabled])", text: "Nudge"
  end

  private

  def save_artifact(name, content)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots", name), content.is_a?(String) ? content : JSON.pretty_generate(content))
  end
end
