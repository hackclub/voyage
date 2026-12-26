# frozen_string_literal: true

require "application_system_test_case"

class PeopleListDialogsTest < ApplicationSystemTestCase
  setup do
    @owner = create_user(username: "bramric")
    @project = create_shipped_project(user: @owner)
    @devlog = create_devlog(@project)
    %w[cornifer iselda quirrel].each do |name|
      fan = create_user(username: name)
      fan.follow!(@owner)
      fan.like!(@devlog)
    end
    sign_in_as(@owner)
  end

  test "the follower count and the like count open their lists" do
    visit profile_path("bramric")
    click_on "3 followers"
    within("dialog#followers-dialog") do
      assert_link "@quirrel"
      assert_link "@cornifer"
    end
    screenshot "people-lists-followers"
    find("dialog#followers-dialog button[aria-label='Close']").click

    visit project_path(@project, view: "public")
    find("button[aria-label='3 reactions']").click
    within("dialog#likers_dialog_devlog_#{@devlog.id}") { assert_link "@iselda" }
    screenshot "people-lists-likers"
  end
end
