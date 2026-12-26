# frozen_string_literal: true

require "test_helper"

class LastNameCheckTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user(first_name: "Ada", last_name: "L")
    sign_in_as @user
  end

  test "the banner and its dialog are on every page" do
    get projects_path

    assert_response :success
    assert_select ".verify-banner", text: /last name.*single letter/i
    assert_select "dialog.gate:not([open])", text: /real last name/i
  end

  test "shipping is refused with a pointer at the banner" do
    project = create_project(user: @user)

    post ship_project_path(project)

    assert_redirected_to project_path(project)
    assert_match(/full last name/i, flash[:alert])
    assert project.reload.draft?
  end

  test "the project shipping blocker opens its own name help dialog" do
    get project_path(create_project(user: @user))

    assert_response :success
    assert_select "#ship-blockers button[data-action='dialog#open']", text: "Why?"
    assert_select "dialog#last-name-dialog", count: 1
    assert_select "dialog#project-last-name-dialog", count: 1 do
      assert_select "a[href='#{Rails.application.config.hack_club_auth.base_url}/identity/edit']"
      assert_select "a[href='mailto:voyage@hackclub.com']"
    end
  end

  test "initials block shipping, short real last names don't" do
    [ "K.", "A.B.", "K L", "AB", " J. " ].each do |initials|
      user = create_user(first_name: "Ada", last_name: initials)
      assert user.last_name_incomplete?, "#{initials.inspect} should count as initials"
      sign_in_as user
      post ship_project_path(create_project(user: user))
      assert_match(/full last name/i, flash[:alert])
    end

    [ "Li", "Ng", "Wu", "O'Neil", "St. John", "NGO" ].each do |name|
      assert_not create_user(first_name: "Ada", last_name: name).last_name_incomplete?, "#{name.inspect} is a real last name"
    end

    get projects_path
    assert_select ".verify-banner", text: /initial/i
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/last_name_initials.html"), response.body)
  end

  test "the next sign-in with a full name clears it" do
    sign_in_as @user, family_name: "Lovelace"
    get projects_path

    assert_select ".verify-banner", count: 0
    assert @user.reload.can_ship?
  end
end
