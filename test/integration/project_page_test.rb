# frozen_string_literal: true

require "test_helper"

class ProjectPageTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user(username: "bramric")
    @project = create_shipped_project(user: @owner)
    @project.approve!(reviewer: create_reviewer, message: "Good.", justification: "Checks out.")
    @project.reload
  end

  test "a pending submission renders too, without its review state" do
    pending = create_shipped_project(user: @owner)
    create_devlog(pending, body: "Wired the ledger up to the coins page and fixed the streak count.")
    pending.devlogs.sole.update!(status: :rejected, review_note: "Not enough here.")

    get project_path(pending)
    assert_response :success
    assert_select ".devlog-body", text: /Wired the ledger/
    assert_select "main", text: /Not enough here|Rejected|Submitted|Pending/, count: 0
  end

  test "the owner's history lists the newest devlog first" do
    project = create_project(user: @owner)
    travel_to(2.days.ago) { create_devlog(project, body: "Older devlog: split the parser into a tokenizer and a tree builder.") }
    travel_to(1.day.ago) { create_devlog(project, body: "Newer devlog: the renderer now draws the tree without flicker.") }

    sign_in_as @owner
    get project_path(project)

    bodies = css_select("#history .devlog-body").map(&:text)
    assert_operator bodies.size, :>=, 2
    assert_match(/Newer devlog/, bodies.first)
    assert_match(/Older devlog/, bodies.last)
    File.write(Rails.root.join("tmp/screenshots/project_history_order.html"), css_select("#history").to_html)
  end

  test "the project page is HTML only" do
    get project_path(@project, format: :json)
    assert_response :not_acceptable
  end

  test "the old profile-nested address redirects permanently to the project page" do
    get "/u/bramric/p/#{@project.id}"
    assert_redirected_to project_path(@project)
    assert_response :moved_permanently
  end

  test "the owner gets their own page, a stranger the public one, at the same address" do
    project = create_shipped_project(user: @owner)
    devlog = create_devlog(project)

    sign_in_as @owner
    get project_path(project)
    assert_select ".devlog-card", count: 0
    assert_select "#history"

    sign_in_as create_user(username: "cornifer")
    get project_path(project)
    assert_select "##{dom_id(devlog)}.devlog-card form[action=?]", devlog_comments_path(devlog)
  end
end
