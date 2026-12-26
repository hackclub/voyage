# frozen_string_literal: true

require "application_system_test_case"

class ShipChecksTest < ApplicationSystemTestCase
  Result = ProjectChecks::Result

  setup do
    @maker = connected_user
    @project = create_project(user: @maker, checks_passed: false)
    stub_hackatime_for(@project)
  end

  test "a hard failure disables the ship button and a warning needs a tick" do
    Doc.create!(title: "Writing a good README", slug: "writing-a-good-readme", heading: "Guides", published: true, body: "Text.")
    record_check_run(@project, results: [
      Result.failure(:demo_reachable, :hard, "The demo link answered 404 Not Found."),
      Result.failure(:readme_visual, :hard, "Add a screenshot, GIF or video of your project to your README. " \
                                            "Badges don't count."),
      Result.failure(:readme_setup, :soft, "The README doesn't say how to install or run the project."),
      Result.pass(:readme_present, :hard)
    ])
    sign_in_as(@maker)

    visit project_path(@project)
    click_on "Ship"
    within("#project_checks") do
      assert_selector "[role=alert]", text: /Demo link loads/
      assert_selector "[role=alert] a", text: "README guide", count: 1
      assert_selector "input[type=checkbox][value=readme_setup][required]"
    end
    assert_selector "#ship-form [type=submit][disabled]"
    screenshot "ship_checks"

    record_check_run(@project, results: [
      Result.failure(:readme_setup, :soft, "The README doesn't say how to install or run the project."),
      Result.failure(:hardware_firmware, :soft, "No firmware source found."),
      Result.pass(:demo_reachable, :hard)
    ])
    visit project_path(@project)
    click_on "Ship"
    within("#project_checks") do
      assert_no_selector "[role=alert]"
      assert_selector "label:has(input[value=readme_setup])", text: "tick to ship anyway"
      assert_selector "label:has(input[value=hardware_firmware][required])", text: "doesn't apply to my project"
    end
    within("#ship-form") do
      choose "No", name: "project[used_tutorial]"
      check "I've tested it end to end and made sure there are no 404s or errors."
      check "I've checked that my screenshot shows the project running and isn't a logo."
    end
    assert_selector "#ship-form [type=submit][disabled]"
    within("#project_checks") do
      find("input[value=readme_setup]").check
      find("input[value=hardware_firmware]").check
    end
    assert_selector "#ship-form [type=submit]:not([disabled])"
    screenshot "ship_checks_warning_only"
  end

  test "a failing check about the repository's contents links to the repository, not the URL field" do
    record_check_run(@project, results: [
      Result.failure(:repo_public, :hard, "We couldn't find a public GitHub repository at this link."),
      Result.failure(:readme_present, :hard, "There's no README in the repository."),
      Result.failure(:new_commits, :hard, "There are no commits since you last shipped this project.")
    ])
    sign_in_as(@maker)

    visit project_path(@project)
    click_on "Ship"
    within("#project_checks") do
      within("[role=alert]", text: /Public repository/) do
        assert_link "Fix repository", href: edit_project_path(@project, anchor: "project_repo_url")
      end
      %w[README New\ commits].each do |label|
        within("[role=alert]", text: /#{label}/) do
          assert_selector "a[href='#{@project.repo_url}'][target=_blank]", text: "Open repository"
          assert_no_link "Fix repository"
        end
      end
    end
    page.current_window.resize_to(1440, 1100)
    screenshot "audit-leftovers/ship_checks_repo_links_1440"
    page.current_window.resize_to(390, 844)
    screenshot "audit-leftovers/ship_checks_repo_links_390"
  end

  test "a draft missing links shows a greyed ship button that lists what is missing" do
    project = create_project(user: @maker, repo_url: "", demo_url: "")
    sign_in_as(@maker)

    visit project_path(project)
    assert_selector ".project-ship[aria-disabled=true]"
    assert_selector ".project-ship[aria-describedby=ship-blockers]"
    assert_selector "#ship-blockers", visible: :visible, text: /a repository URL/
    assert_selector "#ship-blockers", text: /a demo URL/
    assert_no_selector "#ship-form"
    screenshot "ship_blockers"
  end

  test "a greyed ship button says when shipping is paused or identity is unverified" do
    sign_in_as(@maker)
    Setting.current.update!(submissions_locked: true)
    visit project_path(@project)
    assert_selector ".project-ship[aria-disabled=true][aria-describedby=ship-blockers]"
    assert_selector "#ship-blockers", text: "Shipping is paused right now."
    assert_no_selector "#ship-form"
    screenshot "ship_blockers_paused"

    Setting.current.update!(submissions_locked: false)
    @maker.update!(ysws_eligible: false)
    visit project_path(@project)
    assert_selector ".project-ship[aria-disabled=true]"
    assert_selector "#ship-blockers", text: "Shipping is locked until your identity is verified on Hack Club Auth."
    assert_no_text "Shipping is paused right now."
    screenshot "ship_blockers_identity"
  end
end
