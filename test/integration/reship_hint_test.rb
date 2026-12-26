# frozen_string_literal: true

require "test_helper"

class ReshipHintTest < ActionDispatch::IntegrationTest
  SHIP_TAGS = { project_type: "software", platforms: %w[web], used_tutorial: "false" }.freeze

  def approve(project, features)
    record_ship_hours(project, seconds: 5 * 3600)
    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Approved.", justification: "Commits check out.",
                         alternate_tracking: "Read the commits by hand.", technical_features: features }
    }
    assert project.reload.approved?
  end

  test "a reship is refused without a note and keeps the note when given" do
    project = create_shipped_project(user: connected_user)
    project.reject!(reviewer: create_reviewer, reason: "Not yet.")
    sign_in_as(project.user)

    get project_path(project)
    assert_select "#ship textarea[name='project[reship_summary]'][required]"

    post ship_project_path(project), params: { project: SHIP_TAGS.merge(reship_summary: " ") }
    assert project.reload.rejected?
    assert_match(/what's new since your last ship/i, flash[:alert])

    post ship_project_path(project), params: { project: SHIP_TAGS.merge(reship_summary: "Added multiplayer.") }
    assert project.reload.submitted?
    assert_equal "Added multiplayer.", project.ship_note
  end

  test "a reship approval adds the new features after the earlier approved ones" do
    project = create_shipped_project(user: connected_user)
    reviewer = create_reviewer
    sign_in_as reviewer
    approve(project, "Canvas renderer with undo history.")

    sign_in_as project.user
    post ship_project_path(project), params: { project: SHIP_TAGS.merge(reship_summary: "Added multiplayer.") }
    assert project.reload.submitted?

    sign_in_as reviewer
    get review_project_path(project, review_kind: "approve")
    File.write(Rails.root.join("tmp/screenshots/reship-review-form.html").tap { |p| p.dirname.mkpath },
               response.body)
    assert_select "dd", text: "Added multiplayer."
    assert_select "dd", text: "Canvas renderer with undo history."
    assert_select "label", text: /New technical features since the last ship/

    approve(project, "WebSocket lobby with rollback netcode.")

    assert_equal "Canvas renderer with undo history.\n\nNew in ship 2: WebSocket lobby with rollback netcode.",
                 project.hour_reviews.newest_first.first.technical_features
  end
end
