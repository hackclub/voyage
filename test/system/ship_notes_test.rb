# frozen_string_literal: true

require "application_system_test_case"

class ShipNotesSystemTest < ApplicationSystemTestCase
  # Firefox won't shrink a window below 500px, so both sizes are emulated in Chrome.
  driven_by :selenium, using: :headless_chrome, options: { name: :ship_notes_chrome }

  teardown { page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride") }

  SIZES = { "1440" => [ 1440, 900, false ], "390" => [ 390, 844, true ] }.freeze

  def at_each_size
    SIZES.each do |name, (width, height, mobile)|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                      width: width, height: height, deviceScaleFactor: 1, mobile: mobile)
      yield name
      assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, width
    end
  end

  def scroll_to_center(element)
    execute_script("arguments[0].scrollIntoView({ block: 'center', behavior: 'instant' })", element)
  end

  test "an owner edits the ship note and a reviewer opens the earlier version" do
    project = create_project(user: connected_user, title: "Solar tracker")
    stub_hackatime_for(project)
    sign_in_as(project.user)

    at_each_size do |size|
      visit project_path(project)
      click_on "Ship"
      assert_field "Note for your reviewer (optional)"
      screenshot "ship-notes/dialog-#{size}"
    end

    assert project.reload.ship!(actor: project.user, summary: "The login only works in Firefox for now.")
    record_ship_hours(project.reload, seconds: 5 * 3600)

    at_each_size do |size|
      visit project_path(project)
      find(".ship-note-edit summary", text: "Edit note").click
      scroll_to_center(find(".ship-note-edit"))
      screenshot "ship-notes/owner-edit-#{size}"
    end
    fill_in "Note for your reviewer", with: "The login works in every browser now."
    click_on "Save"
    assert_text "Note saved!"
    assert_selector "#history blockquote", text: "The login works in every browser now."

    sign_in_as create_reviewer
    at_each_size do |size|
      visit review_project_path(project, review_kind: "approve")
      assert_selector ".review-decision dd", text: "The login works in every browser now."
      find(".ship-note-versions summary", text: "Edited").click
      assert_selector ".ship-note-versions li", text: "The login only works in Firefox for now."
      scroll_to_center(find(".ship-note-versions"))
      screenshot "ship-notes/reviewer-#{size}"
    end
  end
end
