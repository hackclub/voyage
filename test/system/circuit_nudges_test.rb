# frozen_string_literal: true

require "application_system_test_case"

class CircuitNudgesSystemTest < ApplicationSystemTestCase
  setup do
    @ada = connected_user(name: "Ada", username: "ada")
    @bex = connected_user(name: "Bex", username: "bex")
    @cy = connected_user(name: "Cy", username: "cy")
    circuit = create_circuit(@ada, @bex, @cy)
    week = circuit.current_week!
    week.members.find_by(user: @cy).update!(logged_seconds: Setting.current.circuit_threshold_seconds,
                                            logged_at: Time.current)
  end

  def sign_in_as(user)
    super
    page.execute_script("localStorage.setItem('keep:transitions', 'off')")
    user
  end

  test "a member nudges a teammate who is short on hours" do
    sign_in_as(@ada)
    visit circuit_path
    find("[role=tab]", text: "Members").click
    assert_selector ".circuit-members__row button", count: 1
    screenshot "circuit-nudge-before"

    within(".circuit-members__row[data-member='bex']") { click_on "Nudge" }

    assert_text "Nudged @bex."
    within(".circuit-members__row[data-member='bex']") { assert_selector("button[disabled] time[data-controller=countdown]", text: /\A\d+(h \d+)?m\z/) }
    assert_equal "@ada nudged you", @bex.notifications.nudge.sole.title
    screenshot "circuit-nudge-sent"

    page.execute_script("document.querySelector('[data-member=bex] time').dataset.countdownAtValue = new Date(Date.now() - 1000).toISOString()")
    within(".circuit-members__row[data-member='bex']") { assert_button "Nudge", disabled: false, exact: true }
    screenshot "circuit-nudge-reenabled"

    sign_in_as(@bex)
    visit notifications_path
    assert_text "@ada nudged you"
    screenshot "circuit-nudge-notification"
  end
end
