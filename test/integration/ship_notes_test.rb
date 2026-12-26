# frozen_string_literal: true

require "test_helper"

class ShipNotesTest < ActionDispatch::IntegrationTest
  SHIP_TAGS = { project_type: "software", platforms: %w[web], used_tutorial: "false" }.freeze

  def ship_with_note(project, note)
    assert project.ship!(actor: project.user, summary: note)
    record_ship_hours(project.reload, seconds: 5 * 3600)
  end

  def edit_note(project, body) = patch(project_ship_note_path(project), params: { ship_note: { body: body } })

  def save_page(name)
    path = Rails.root.join("tmp/screenshots/ship-notes/#{name}.html")
    path.dirname.mkpath
    File.write(path, response.body)
  end

  test "a first ship takes an optional note and reviewers see it" do
    project = create_project(user: connected_user)
    sign_in_as(project.user)

    get project_path(project)
    assert_select "#ship textarea[name='project[reship_summary]']:not([required])"

    post ship_project_path(project), params: { project: SHIP_TAGS.merge(reship_summary: " Use Firefox. ") }
    assert project.reload.submitted?
    assert_equal "Use Firefox.", project.ship_note

    sign_in_as create_reviewer
    get review_project_path(project, review_kind: "approve")
    assert_select "#review_decision_form dd", text: "Use Firefox."
    assert_select "blockquote", text: "Use Firefox."
    save_page "review-first-ship"
  end

  test "a first ship without a note still ships" do
    project = create_project(user: connected_user)
    sign_in_as(project.user)

    post ship_project_path(project), params: { project: SHIP_TAGS.merge(reship_summary: " ") }

    assert project.reload.submitted?
    assert_nil project.ship_note
  end

  test "an owner edits the note and reviewers can read every earlier version" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    sign_in_as(project.user)

    get project_path(project)
    assert_select "form[action=?] textarea", project_ship_note_path(project), text: "Use Firefox."

    edit_note(project, "Use Chrome.")
    assert_redirected_to project_path(project, anchor: project.latest_ship_event.anchor)
    edit_note(project, "Any browser works.")
    assert_equal "Any browser works.", project.reload.ship_note
    assert_equal [ "Use Firefox.", "Use Chrome." ], project.latest_ship_event.ship_note_revisions.map(&:body)

    get project_path(project)
    assert_no_match(/Use Firefox|Use Chrome/, response.body)

    sign_in_as create_reviewer
    get review_project_path(project, review_kind: "approve")
    assert_select "#review_decision_form dd", text: "Any browser works."
    assert_select ".ship-note-versions summary", text: /\AEdited/
    assert_select ".ship-note-versions li", count: 2
    assert_select ".ship-note-versions li", text: /Use Firefox\./
    assert_select "form[action=?]", project_ship_note_path(project), count: 0
    save_page "review-edited"
  end

  test "a note can be added after shipping without one, and cleared on a first ship" do
    project = create_shipped_project
    sign_in_as(project.user)

    edit_note(project, "Use Firefox.")
    assert_equal "Use Firefox.", project.reload.ship_note
    edit_note(project, "")
    assert_nil project.reload.ship_note
    assert_equal [ "", "Use Firefox." ], project.latest_ship_event.ship_note_revisions.map(&:body)

    sign_in_as create_reviewer
    get review_project_path(project)
    assert_select ".ship-note-versions li", text: /No note/
    assert_select ".ship-note-versions li", text: /Use Firefox\./
  end

  test "saving the same text records no edit" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    sign_in_as(project.user)

    edit_note(project, " Use Firefox. ")

    assert_empty ShipNoteRevision.all
  end

  test "a reship note can't be blank and no note can pass the length limit" do
    project = create_shipped_project
    project.reject!(reviewer: create_reviewer, reason: "Not yet.")
    ship_with_note(project.reload, "Added multiplayer.")
    sign_in_as(project.user)

    edit_note(project, " ")
    assert_match(/what's new/i, flash[:alert])
    edit_note(project, "a" * 5_001)
    assert_match(/5,000/, flash[:alert])

    assert_equal "Added multiplayer.", project.reload.ship_note
    assert_empty ShipNoteRevision.all
  end

  test "the note locks once a reviewer decides" do
    { approved: "Approved", rejected: "Rejected" }.each_key do |verdict|
      project = create_project
      ship_with_note(project, "Use Firefox.")
      if verdict == :approved
        release_project(project)
      else
        project.reject!(reviewer: create_reviewer, reason: "Not yet.")
      end
      sign_in_as(project.user)

      get project_path(project)
      assert_select "form[action=?]", project_ship_note_path(project), count: 0
      edit_note(project, "Too late.")

      assert_match(/already made a decision/, flash[:alert])
      assert_equal "Use Firefox.", project.reload.ship_note
    end
    assert_empty ShipNoteRevision.all
  end

  test "an edit from a stale copy of the project is refused after a decision" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    stale = Project.find(project.id)
    project.reject!(reviewer: create_reviewer, reason: "Not yet.")

    assert_match(/already made a decision/, stale.edit_ship_note("Too late."))
    assert_equal "Use Firefox.", project.reload.ship_note
  end

  test "editing after a reship leaves the earlier ship's note alone" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    first = project.latest_ship_event
    project.reject!(reviewer: create_reviewer, reason: "Not yet.")
    ship_with_note(project.reload, "Added multiplayer.")
    sign_in_as(project.user)

    edit_note(project, "Added multiplayer and replays.")

    assert_equal "Use Firefox.", first.reload.body
    assert_equal "Added multiplayer and replays.", project.reload.ship_note
  end

  test "nobody but the owner can edit the note, and drafts have none to edit" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    [ create_user, create_reviewer, create_user(admin: true) ].each do |other|
      sign_in_as(other)
      edit_note(project, "Changed by someone else.")
      assert_response :not_found
    end
    assert_equal "Use Firefox.", project.reload.ship_note

    draft = create_project
    sign_in_as(draft.user)
    edit_note(draft, "Not shipped yet.")
    assert_redirected_to project_path(draft)
    assert_empty ShipNoteRevision.all
  end

  test "edits are refused while submissions are locked" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    Setting.current.update!(submissions_locked: true)
    sign_in_as(project.user)

    get project_path(project)
    assert_select "form[action=?]", project_ship_note_path(project), count: 0
    edit_note(project, "Use Chrome.")

    assert_equal "Use Firefox.", project.reload.ship_note
  end

  test "the public page shows neither the note nor its earlier versions" do
    project = create_project(user: create_user(username: "myla"))
    ship_with_note(project, "Use Firefox.")
    assert_nil project.edit_ship_note("Use Chrome.")
    release_project(project)
    sign_in_as(create_user)

    get project_path(project)
    assert_response :success
    assert_no_match(/Use Firefox|Use Chrome/, response.body)
  end

  test "the data export holds the member's own notes and earlier versions" do
    project = create_project
    ship_with_note(project, "Use Firefox.")
    assert_nil project.edit_ship_note("Use Chrome.")
    other = create_project
    ship_with_note(other, "Someone else's note.")
    sign_in_as(project.user)

    get export_settings_path

    data = JSON.parse(response.body)
    assert_equal [ "Use Chrome." ], data["ship_notes"].map { it["body"] }
    assert_equal [ "Use Firefox." ], data["ship_note_revisions"].map { it["body"] }
    assert_no_match(/Someone else's note/, response.body)
  end
end
