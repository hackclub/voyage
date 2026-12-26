# frozen_string_literal: true

require "application_system_test_case"

class ProjectShipSystemTest < ApplicationSystemTestCase
  # Firefox won't shrink a window below 500px, so both sizes are emulated in Chrome.
  driven_by :selenium, using: :headless_chrome, options: { name: :project_ship_chrome }

  teardown { page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride") }

  SIZES = { "1440" => [ 1440, 900, false ], "390" => [ 390, 844, true ] }.freeze

  def at_each_size
    SIZES.each do |name, (width, height, mobile)|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                      width: width, height: height, deviceScaleFactor: 1, mobile: mobile)
      yield name
      assert_equal width, page.evaluate_script("window.innerWidth")
    end
  end

  test "with Hackatime links and an expired token, Ship waits and Reconnect is the one primary key" do
    user = connected_user(hackatime_token_expires_at: 1.day.ago)
    project = create_project(user: user, title: "Solar tracker")
    sign_in_as(user)

    at_each_size do |size|
      visit project_path(project)
      assert_selector ".project-ship.key--wait", text: "Ship"
      assert_text "Reconnect Hackatime first"
      assert_selector "main .key--primary", count: 1
      assert_selector "main .key--primary", text: "Reconnect"
      assert_no_selector "#ship-form", visible: :all
      screenshot "project-ship/expired-#{size}"
    end
  end

  test "the ship dialog starts with the tutorial question unanswered and won't submit without it" do
    user = connected_user
    project = create_project(user: user, title: "Solar tracker")
    stub_hackatime_for(project)
    sign_in_as(user)

    at_each_size do |size|
      visit project_path(project)
      click_on "Ship"
      within("#ship-form") do
        assert_no_checked_field "project[used_tutorial]", visible: :all
        assert_selector "input[name='project[used_tutorial]'][required]", count: 2, visible: :all
      end
      screenshot "project-ship/dialog-unanswered-#{size}"

      find("[data-coin-estimate='19']", text: "Up to 19 coins").scroll_to(:center)
      find_button("How this is worked out").click
      bubble = find(".hint.is-open .hint__bubble", text: "Reviewers can approve fewer hours.")
      assert bubble.evaluate_script("(() => { const b = this.getBoundingClientRect(), p = this.closest('.gate__panel').getBoundingClientRect(); return b.left >= p.left && b.right <= p.right && b.top >= p.top && this.contains(document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2)) })()"),
             "the explanation is cut off at #{size}"
      screenshot "project-ship/dialog-coin-hint-#{size}"
    end

    within("#ship-form") do
      assert_button "Ship", disabled: true
      choose "No", name: "project[submitted_elsewhere]"
      check "I've tested it end to end and made sure there are no 404s or errors."
      check "I've checked that my screenshot shows the project running and isn't a logo."
      assert_button "Ship", disabled: true
      choose "Yes", name: "project[used_tutorial]"
      assert_button "Ship", disabled: true
      fill_in "Tutorial link", with: "https://example.com/guide"
      assert_button "Ship", disabled: false
    end
    screenshot "project-ship/dialog-complete"
  end

  test "a reship shows earlier tutorial links and programmes locked and submits without re-answering" do
    user = connected_user
    project = create_shipped_project(user: user, title: "Solar tracker", submitted_elsewhere: true,
                                     elsewhere_programs: "Highway", tutorial_links: [ "https://example.com/old-guide" ])
    project.reject!(reviewer: create_reviewer, reason: "Not yet.")
    record_check_run(project)
    stub_hackatime_for(project)
    sign_in_as(user)

    at_each_size do |size|
      visit project_path(project)
      find("a.project-ship").click
      within("#ship-form") do
        assert_selector "[data-ship-dialog-target='lockedTutorialLink']", text: "https://example.com/old-guide"
        assert_text "Highway"
        assert_no_field "project[used_tutorial]", type: :radio
      end
      screenshot "project-ship/reship-locked-#{size}"
    end

    within("#ship-form") do
      fill_in "What's new since your last ship?", with: "Added a second panel."
      check "I've tested it end to end and made sure there are no 404s or errors."
      check "I've checked that my screenshot shows the project running and isn't a logo."
      click_on "Add another link"
      find_all("input[name='project[tutorial_links][]']").last.fill_in(with: "https://example.com/new-guide")
      click_on "Reship"
    end
    assert_no_selector "#ship[open]"
    assert_predicate project.reload, :submitted?
    assert_equal %w[https://example.com/old-guide https://example.com/new-guide], project.tutorial_links
    assert_equal "Highway", project.elsewhere_programs
  end

  test "a software ship needs the tested end to end box ticked and a hardware ship doesn't show it" do
    user = connected_user
    software = create_project(user: user, title: "Weather app")
    hardware = create_project(user: user, title: "Solar tracker", project_type: :hardware, platforms: [])
    stub_hackatime_for(software)
    sign_in_as(user)
    tested = "I've tested it end to end and made sure there are no 404s or errors."

    visit project_path(hardware)
    click_on "Ship"
    within("#ship-form") do
      assert_no_field tested
      assert_unchecked_field "I've checked that my screenshot shows the hardware in a photo or render and isn't a logo."
    end

    visit project_path(software)
    click_on "Ship"
    within("#ship-form") do
      assert_selector "input[type=checkbox][required]#project_tested_end_to_end"
      choose "No", name: "project[used_tutorial]"
      assert_button "Ship", disabled: true
    end
    screenshot "project-ship/tested-end-to-end"

    within("#ship-form") do
      check tested
      assert_button "Ship", disabled: true
      check "I've checked that my screenshot shows the project running and isn't a logo."
      click_on "Ship"
    end
    assert_no_selector "#ship[open]"
    assert_predicate software.reload, :submitted?
  end

  test "an empty devlog shows one error under the field" do
    user = connected_user
    project = create_project(user: user, hackatime_names: %w[thing])
    project.hackatime_links.first.update!(counted_seconds: 8.hours.to_i)
    sign_in_as(user)

    at_each_size do |size|
      visit project_path(project)
      click_on "Post devlog"
      assert_selector "#devlog_body_error", exact_text: "Is empty. Try writing a bit about what you completed!"
      scroll_to find("#devlog_body_error"), align: :center
      screenshot "project-ship/devlog-empty-#{size}"
    end
  end

  test "a must-fix check links to the field on the edit page" do
    user = connected_user
    project = create_project(user: user, checks_passed: false)
    record_check_run(project, results: [
      ProjectChecks::Result.failure(:demo_reachable, :hard, "The demo link answered 404 Not Found.")
    ])
    sign_in_as(user)

    visit project_path(project)
    click_on "Ship"
    within("#project_checks") { click_on "Fix playable URL" }

    assert_current_path edit_project_path(project)
    assert_selector "#project_demo_url"
    assert_equal "#project_demo_url", page.evaluate_script("location.hash")
  end

  test "a YouTube playable URL shows the public video hint on the form and when the check couldn't run" do
    user = connected_user
    project = create_project(user: user, checks_passed: false, demo_url: "https://youtu.be/unlVideo001")
    record_check_run(project, results: [
      ProjectChecks::Result.error(:demo_video_public, :hard, "Couldn't run this check.")
    ])
    sign_in_as(user)
    hint = "YouTube videos have to be public. You can't ship an unlisted or private one."

    visit project_path(project)
    click_on "Ship"
    within("#project_checks") { assert_text "Couldn't check demo video" }
    screenshot "project-ship/youtube-unchecked"

    visit edit_project_path(project)
    assert_text hint
    fill_in "Playable URL", with: "https://notyoutube.com/watch"
    assert_no_text hint
    fill_in "Playable URL", with: "m.youtube.com/watch?v=unlVideo001"
    assert_text hint
    scroll_to find("#project_demo_url"), align: :center
    screenshot "project-ship/youtube-hint"
  end
end
