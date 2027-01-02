# frozen_string_literal: true

require "test_helper"

class ReviewFlowTest < ActionDispatch::IntegrationTest
  def review_requests(project)
    [
      [ :get, review_root_path ],
      [ :get, review_projects_path ],
      [ :get, review_project_path(project) ],
      [ :get, review_project_lapses_path(project) ],
      [ :post, review_project_comments_path(project), { project_event: { body: "Let me in" } } ],
      [ :post, review_project_flag_path(project), { project_event: { body: "Let me in" } } ],
      [ :patch, review_project_assignment_path(project),
        { assignment: { reviewer_ids: [ create_reviewer.id ] } } ],
      [ :post, review_project_decision_path(project),
        { review_decision: { verdict: "approve", message: "Mine now", justification: "Because" } } ],
      [ :patch, review_project_devlog_path(project, create_devlog(project)),
        { verdict: "approve" } ]
    ]
  end

  test "every review route 404s for a participant" do
    project = create_shipped_project
    sign_in_as create_user

    review_requests(project).each do |verb, path, params|
      public_send(verb, path, params: params)
      assert_response :not_found, "#{verb.upcase} #{path} was reachable by a participant"
    end

    assert project.reload.submitted?
    assert_equal %w[shipped devlogged], project.events.map(&:kind)
    assert project.devlogs.sole.pending?
  end

  test "every review route bounces a signed-out visitor to the front gate" do
    project = create_shipped_project

    review_requests(project).each do |verb, path, params|
      public_send(verb, path, params: params)
      assert_redirected_to root_path
    end

    assert project.reload.submitted?
  end

  test "an admin sees the same queue" do
    create_shipped_project(title: "Needle")
    sign_in_as create_user(admin: true)

    get review_root_path
    assert_response :success
    assert_select ".review-card h3", text: "Needle"
  end

  test "a draft is not in the panel, and its id cannot be guessed into view" do
    draft = create_project(title: "Not finished")
    sign_in_as create_reviewer

    get review_root_path
    assert_select "a", text: "Not finished", count: 0

    get review_project_path(draft)
    assert_response :not_found
  end

  test "the reviewers' page shows internal notes and the participant's does not" do
    project = create_shipped_project
    reviewer = create_reviewer
    project.comment!(actor: reviewer, body: "Commits look padded to me.", internal: true)
    project.comment!(actor: reviewer, body: "Could you add a README?", internal: false)

    sign_in_as reviewer
    get review_project_path(project)
    assert_response :success
    assert_match "Commits look padded to me.", response.body
    assert_match "Could you add a README?", response.body

    delete sign_out_path
    sign_in_as project.user
    get project_path(project)
    assert_response :success
    assert_no_match "Commits look padded to me.", response.body
    assert_match "Could you add a README?", response.body
  end

  test "an internal justification never reaches the participant" do
    project = create_shipped_project
    project.approve!(reviewer: create_reviewer, message: "Nicely done.",
                     justification: "Discounted two hours of setup.")

    sign_in_as project.user
    get project_path(project)
    assert_match "Nicely done.", response.body
    assert_no_match "Discounted two hours of setup.", response.body
  end

  test "an admin's edit shows up in the trail with their name on it" do
    project = create_shipped_project
    admin = create_user(admin: true, name: "Quirrel")

    sign_in_as admin
    patch admin_project_path(project), params: {
      project: { repo_url: "https://github.com/hackclub/voyage" }
    }

    get review_project_path(project)
    assert_match "Quirrel", response.body
    assert_match "github.com/hackclub/voyage", response.body
  end

  test "an admin changing the links on a queued submission refetches its hours" do
    project = create_shipped_project(hackatime_names: %w[alpha])
    record_ship_hours(project, seconds: 3600)

    sign_in_as create_user(admin: true)
    patch admin_project_path(project), params: { project: { hackatime_project_names: %w[alpha beta] } }

    snapshot = project.reload.current_ship_snapshot
    assert_equal %w[alpha beta], snapshot.link_names
    assert_not snapshot.fetched?
    assert_enqueued_with job: ShipSnapshotFetchJob, args: [ snapshot.id ]
  end

  test "a reviewer can flag a submission for an admin without deciding it" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_flag_path(project), params: {
      project_event: { body: "The commit history looks generated." }
    }

    assert_redirected_to review_project_path(project)
    event = project.events.reload.last
    assert event.flagged?
    assert event.internal?
    assert project.reload.submitted?
    assert project.flagged?
  end

  test "a flagged submission leaves the standard queue for the admins' list" do
    flagged = create_shipped_project(title: "Under suspicion")
    waiting = create_shipped_project(title: "Ordinary")
    flagged.flag!(actor: create_reviewer, body: "Padded commits.")

    sign_in_as create_reviewer
    get review_root_path

    assert_equal [ waiting ], Project.awaiting_review.to_a
    assert_select "[data-list=waiting] h3", text: "Under suspicion", count: 0
    assert_select ".stat-filter", text: /1\s*Flagged/

    get review_root_path(list: "flagged")
    assert_select "[data-list=flagged] h3", text: "Under suspicion"
  end

  test "a Hackatime-banned member's ship leaves the queue until the ban is lifted or overridden" do
    banned = create_shipped_project(title: "Banned owner")
    waiting = create_shipped_project(title: "Ordinary")
    reviewer = create_reviewer
    banned.retag!(actor: create_user(admin: true), reviewers: [ reviewer ])
    banned.user.update_columns(hackatime_trust_level: "red")

    sign_in_as reviewer
    get review_root_path

    File.write(Rails.root.join("tmp/screenshots/review_queue_banned_owner.html"), response.body)
    assert_equal [ waiting ], Project.awaiting_review.to_a
    assert_select "h3", text: "Ordinary"
    assert_select "h3", text: "Banned owner", count: 0
    assert_nil banned.reload.review_queue_position

    get review_project_path(banned)
    assert_response :success

    banned.user.update_columns(hackatime_ban_overridden_at: Time.current)
    get review_root_path
    assert_select "h3", text: "Banned owner"

    banned.user.update_columns(hackatime_trust_level: "blue", hackatime_ban_overridden_at: nil)
    get review_root_path
    assert_select "h3", text: "Banned owner"
  end

  test "only an admin can decide a flagged submission" do
    project = create_shipped_project
    reviewer = create_reviewer
    project.flag!(actor: reviewer, body: "Needs a second look.")

    sign_in_as reviewer
    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Fine by me.", justification: "Looks ok." }
    }

    assert_response :unprocessable_content
    assert_match "Only an admin, or a reviewer an admin tags, can decide it", response.body
    assert project.reload.submitted?
  end

  test "an admin decides a flagged submission and the flag comes with it" do
    project = create_shipped_project
    project.flag!(actor: create_reviewer, body: "Needs a second look.")

    sign_in_as create_user(admin: true)
    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Checked.", justification: "Commits check out.", alternate_tracking: "Read the commits by hand.",
                         technical_features: "A parser." }
    }

    assert project.reload.approved?
  end

  test "a reviewer an admin tags on a flagged submission can decide it" do
    project = create_shipped_project
    reviewer = create_reviewer
    project.flag!(actor: create_reviewer, body: "Needs a second look.")
    project.retag!(actor: create_user(admin: true), reviewers: [ reviewer ])

    sign_in_as reviewer
    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Checked.", justification: "Commits check out.", alternate_tracking: "Read the commits by hand.",
                         technical_features: "A parser." }
    }

    File.write(Rails.root.join("tmp/screenshots/flagged_tagged_reviewer_decision.html"), response.body)
    assert project.reload.approved?
  end

  test "an admin can put a flagged submission back in the queue" do
    project = create_shipped_project
    project.flag!(actor: create_reviewer, body: "Needs a second look.")

    sign_in_as create_user(admin: true)
    delete review_project_flag_path(project), params: {
      project_event: { body: "Checked the commits myself." }
    }

    assert_not project.reload.flagged?
    assert project.events.reload.last.unflagged?
    assert_includes Project.awaiting_review, project
  end

  test "a reviewer cannot unflag what they flagged" do
    project = create_shipped_project
    reviewer = create_reviewer
    project.flag!(actor: reviewer, body: "Needs a second look.")

    sign_in_as reviewer
    delete review_project_flag_path(project)

    assert_response :not_found
    assert project.reload.flagged?
  end

  test "a flag needs a reason" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_flag_path(project), params: { project_event: { body: "" } }

    assert_equal 1, project.events.reload.count
  end

  test "a flag never reaches the participant" do
    project = create_shipped_project
    project.events.create!(actor: create_reviewer, kind: :flagged, visibility: :internal,
                           body: "Second pair of eyes please.")

    sign_in_as project.user
    get project_path(project)
    assert_no_match "Second pair of eyes please.", response.body
  end

  # --- Tagging a reviewer -------------------------------------------------

  test "a reviewer can tag several people at once, and the trail records each" do
    project = create_shipped_project
    quill = create_reviewer(username: "quill")
    wren = create_user(admin: true, username: "wren")
    sign_in_as create_reviewer

    patch review_project_assignment_path(project), params: {
      assignment: { reviewer_ids: [ "", quill.id, wren.id ] }
    }

    assert_redirected_to review_project_path(project)
    assert_equal [ quill, wren ].sort_by(&:id), project.reload.assigned_reviewers.sort_by(&:id)
    assert project.submitted?

    events = project.events.reload.last(2)
    assert events.all?(&:assigned?)
    assert events.all?(&:internal?)
    assert_equal [ quill.id, wren.id ].sort, events.map { |event| event.details["reviewer_id"] }.sort

    follow_redirect!
    assert_select "body", text: /tagged @quill for review/
    assert_select "body", text: /tagged @wren for review/
    assert_select "body", text: /Tagged for @quill/
    assert_select "body", text: /Tagged for @wren/
  end

  test "a tagged submission sits in that reviewer's own section above the rest" do
    tagged = create_shipped_project(title: "Handed over")
    create_shipped_project(title: "Ordinary")
    me = create_reviewer
    tagged.retag!(actor: create_reviewer, reviewers: [ me, create_reviewer ])

    sign_in_as me
    get review_root_path

    assert_select "[data-section=mine]" do
      assert_select "h3", text: "Handed over"
      assert_select "h3", text: "Ordinary", count: 0
    end
    assert_select "[data-section=queue]" do
      assert_select "h3", text: "Handed over", count: 0
      assert_select "h3", text: "Ordinary"
    end
  end

  test "another reviewer still sees a tagged submission in the queue, marked with the tag" do
    project = create_shipped_project(title: "Handed over")
    project.retag!(actor: create_reviewer,
                   reviewers: [ create_reviewer(username: "quill"), create_reviewer(username: "wren") ])

    sign_in_as create_reviewer
    get review_root_path

    assert_select "[data-section=mine]", count: 0
    assert_select "[data-section=queue]" do
      assert_select "h3", text: "Handed over"
      assert_select "p", text: /Tagged for @quill and @wren/
    end
  end

  test "saving a changed set writes one event per person added or removed" do
    project = create_shipped_project
    quill = create_reviewer(username: "quill")
    wren = create_reviewer(username: "wren")
    kept = create_reviewer(username: "kept")
    project.retag!(actor: create_reviewer, reviewers: [ quill, kept ])
    sign_in_as create_reviewer

    assert_difference -> { project.events.count }, 2 do
      patch review_project_assignment_path(project),
            params: { assignment: { reviewer_ids: [ kept.id, wren.id ] } }
    end

    assert_equal [ kept, wren ].sort_by(&:id), project.reload.assigned_reviewers.sort_by(&:id)
    follow_redirect!
    assert_select "body", text: /untagged @quill/
    assert_select "body", text: /tagged @wren for review/
    assert_select "body", text: /Tagged @wren\. Untagged @quill\./
  end

  test "saving the same set writes nothing" do
    project = create_shipped_project
    tagged = create_reviewer
    project.retag!(actor: create_reviewer, reviewers: [ tagged ])
    sign_in_as create_reviewer

    assert_no_difference -> { project.events.count } do
      patch review_project_assignment_path(project), params: { assignment: { reviewer_ids: [ tagged.id ] } }
    end
    assert_equal [ tagged ], project.reload.assigned_reviewers.to_a
  end

  test "a participant cannot be tagged" do
    project = create_shipped_project
    sign_in_as create_reviewer

    patch review_project_assignment_path(project),
          params: { assignment: { reviewer_ids: [ create_user.id ] } }

    assert_empty project.reload.assigned_reviewers
    assert_equal 1, project.events.reload.count
  end

  test "an empty set removes every tag" do
    project = create_shipped_project
    project.retag!(actor: create_reviewer, reviewers: [ create_reviewer(username: "quill") ])
    sign_in_as create_reviewer

    patch review_project_assignment_path(project), params: { assignment: { reviewer_ids: [ "" ] } }

    assert_empty project.reload.assigned_reviewers
    assert project.events.reload.last.unassigned?
    follow_redirect!
    assert_select "body", text: /untagged @quill/
  end

  test "a tag never reaches the participant" do
    project = create_shipped_project
    project.retag!(actor: create_reviewer, reviewers: [ create_reviewer(username: "quill") ])

    sign_in_as project.user
    get project_path(project)
    assert_no_match "@quill", response.body
  end

  # --- Deciding -----------------------------------------------------------

  test "a reviewer can leave an internal note" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_comments_path(project), params: {
      project_event: { body: "Waiting on the demo link.", internal: "1" }
    }

    assert_redirected_to review_project_path(project)
    assert project.events.reload.last.internal?
    assert_empty project.user.notifications.message
  end

  test "a comment can be forwarded to the participant instead, and they're told about it" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_comments_path(project), params: {
      project_event: { body: "Which platforms did you test on?", internal: "0" }
    }

    assert project.events.reload.last.shared?
    note = project.user.notifications.message.sole
    assert_equal "Which platforms did you test on?", note.body
  end

  test "sending a submission back requires a reason" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "reject", message: "" }
    }

    assert_response :unprocessable_content
    assert_match "cannot be blank", response.body
    assert project.reload.submitted?
  end

  test "approving requires an internal justification as well as a note" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Looks good.", justification: "" }
    }

    assert_response :unprocessable_content
    assert_match "internal case for approving", response.body
    assert project.reload.submitted?
  end

  test "a full rejection sends it back with the reason attached" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "reject", message: "The demo link 404s." }
    }

    assert_redirected_to review_project_path(project)
    assert project.reload.rejected?

    delete sign_out_path
    sign_in_as project.user
    get project_path(project)
    assert_match "The demo link 404s.", response.body
    assert_match "Reship your project", response.body
  end

  test "a full approval closes the submission" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Approved.", justification: "Commits check out.", alternate_tracking: "Read the commits by hand.",
                         technical_features: "A parser." }
    }

    assert project.reload.approved?
    assert_equal %w[shipped hours approved justified], project.events.oldest_first.pluck(:kind)
  end

  test "a reviewer cannot decide their own submission" do
    reviewer = create_reviewer
    project = create_shipped_project(user: reviewer)
    sign_in_as reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Mine is great.", justification: "By me." }
    }

    assert_response :unprocessable_content
    assert_match "can&#39;t review your own submission", response.body
    assert project.reload.submitted?
  end

  test "a super admin can decide their own submission" do
    boss = create_user(role: :super_admin)
    project = create_shipped_project(user: boss)
    sign_in_as boss

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Mine is great.", justification: "By me.", alternate_tracking: "Read the commits by hand.",
                         technical_features: "A parser." }
    }

    assert project.reload.approved?
    assert_equal boss, project.events.find_by(kind: :approved).actor
  end

  test "the second reviewer to press a button is told why nothing happened" do
    project = create_shipped_project
    project.reject!(reviewer: create_reviewer, reason: "No.")
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Yes.", justification: "Because." }
    }

    assert_response :unprocessable_content
    assert_match "Only a submission waiting for review can be decided.", response.body
    assert project.reload.rejected?
  end

  test "a participant ships a draft and it lands in the queue" do
    project = create_project(user: connected_user)
    sign_in_as project.user

    post ship_project_path(project), params: { project: { used_tutorial: "false" } }

    assert_redirected_to project_path(project)
    assert project.reload.submitted?
    assert project.events.sole.shipped?
  end

  test "a participant cannot ship somebody else's draft" do
    project = create_project
    sign_in_as create_user

    post ship_project_path(project)
    assert_response :not_found
    assert project.reload.draft?
  end

  test "a submission in the queue is read-only for its owner until it is decided" do
    project = create_shipped_project(hackatime_names: %w[alpha])
    sign_in_as project.user

    get edit_project_path(project)
    assert_response :success
    assert_select ".review-lock", text: /in review/
    assert_select "#project_title[disabled]"

    patch project_path(project), params: { project: { hackatime_project_names: %w[alpha beta] } }
    assert_redirected_to project_path(project)
    assert_match(/being reviewed/, flash[:alert])
    assert_equal %w[alpha], project.reload.hackatime_links.map(&:hackatime_project_name)

    project.reject!(reviewer: create_reviewer, reason: "Not yet.")
    patch project_path(project), params: { project: { title: "Renamed" } }
    assert_equal "Renamed", project.reload.title
  end

  test "shipping is refused once the round has closed" do
    project = create_project
    Setting.current.update!(submissions_locked: true)
    sign_in_as project.user

    post ship_project_path(project)

    assert project.reload.draft?
  end

  test "ticking high quality pays a gem on top of the coins" do
    project = create_shipped_project
    before_coins = project.user.coins
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Lovely.", justification: "Read it all.",
                         high_quality: "1", alternate_tracking: "Read the commits by hand.",
                         technical_features: "A parser." }
    }

    assert project.reload.approved?
    assert_predicate project, :high_quality?
    assert_equal 1, project.user.gems
    assert_equal before_coins + LedgerEntry::COIN_VALUES["approved"], project.user.coins
  end

  test "an approval without the tick pays no gems" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "approve", message: "Fine.", justification: "Read it all.", alternate_tracking: "Read the commits by hand.",
                         technical_features: "A parser." }
    }

    assert project.reload.approved?
    assert_not project.high_quality?
    assert_equal 0, project.user.gems
  end

  test "a rejection ignores the tick" do
    project = create_shipped_project
    sign_in_as create_reviewer

    post review_project_decision_path(project), params: {
      review_decision: { verdict: "reject", message: "Not yet.", high_quality: "1" }
    }

    assert project.reload.rejected?
    assert_not project.high_quality?
    assert_equal 0, project.user.gems
  end
end
