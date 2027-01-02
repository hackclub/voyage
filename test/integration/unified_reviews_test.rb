# frozen_string_literal: true

require "test_helper"

class UnifiedReviewsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user(admin: true)
    @reviewer = create_reviewer
    @project = create_shipped_project
    @project.approve!(reviewer: @reviewer, message: "Good.", justification: nil,
                      hours: @project.next_hour_review(reviewer: @reviewer))
    @review = @project.reload.hour_reviews.sole
    @review.update!(airtable_record_id: "recExp", exported_at: Time.current)
  end

  def with_ysws
    config = Rails.application.config.airtable
    was = config.ysws_base_id
    config.ysws_base_id = "appYsws"
    with_airtable { yield }
  ensure
    config.ysws_base_id = was
  end

  def record_url = airtable_url("/v0/appYsws/#{ERB::Util.url_encode('YSWS Project Submission')}/recExp")

  test "every unified review route 404s for a participant and a reviewer" do
    requests = [
      [ :get, review_unified_reviews_path ],
      [ :get, review_unified_review_path(@review) ],
      [ :post, submit_review_unified_review_path(@review) ],
      [ :post, revert_review_unified_review_path(@review), { reason: "No." } ],
      [ :post, return_review_review_unified_review_path(@review), { reason: "No." } ],
      [ :post, message_review_unified_review_path(@review), { recipient: "reviewer", text: "Hi." } ],
      [ :post, reexport_review_unified_review_path(@review) ]
    ]

    [ create_user, @reviewer ].each do |user|
      sign_in_as(user)
      requests.each do |verb, path, params|
        public_send(verb, path, params: params)
        assert_response :not_found, "#{verb.upcase} #{path} should 404 for #{user.role}"
      end

      get user == @reviewer ? review_root_path : overview_path
      assert_response :success
      assert_select "a", text: "Unified DB reviews", count: 0
    end
  end

  test "the record page still renders when Airtable is down" do
    stub_request(:any, record_url).to_timeout

    sign_in_as(@admin)
    with_ysws { get review_unified_review_path(@review) }

    assert_response :success
    assert_select "p", text: /Only Voyage's own data is shown/
    assert_select "dd", text: /recExp/
  end

  test "submitting ticks the checkbox and stamps the round" do
    stub_airtable(record_url, { id: "recExp", fields: { "Address (Line 1)" => "1 Crossroads Way" } })

    sign_in_as(@admin)
    with_ysws { post submit_review_unified_review_path(@review) }

    assert_redirected_to review_unified_review_path(@review)
    assert_requested(:patch, record_url) do |request|
      JSON.parse(request.body)["fields"] == { Airtable::YswsRecord::SUBMIT_FIELD => true }
    end
    assert @review.reload.unified_submitted?
    assert_equal @admin.id, @review.unified_submitted_by_id
  end

  test "a round whose Airtable record has no address can't be submitted, even if the member has added one since" do
    @project.user.update!(address_line_1: "1 Crossroads Way")
    stub_airtable(record_url, { id: "recExp", fields: { "Address (Line 1)" => " ", "City" => "Dirtmouth" } })
    stub_airtable(airtable_url("/v0/meta/bases/appYsws/tables"), { tables: [] })

    sign_in_as(@admin)
    with_ysws do
      get review_unified_review_path(@review)
      assert_select "form[action=?]", submit_review_unified_review_path(@review), count: 0
      assert_select "p", text: /has no address/
      FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
      File.write(Rails.root.join("tmp/screenshots/unified_review_no_address.html"), response.body)

      post submit_review_unified_review_path(@review)
    end

    assert_match(/has no address/, flash[:alert])
    assert_not @review.reload.unified_submitted?
    assert_not_requested :patch, record_url
  end

  test "a failed submit stamps nothing" do
    stub_request(:any, record_url).to_timeout

    sign_in_as(@admin)
    with_ysws { post submit_review_unified_review_path(@review) }

    assert_redirected_to review_unified_review_path(@review)
    assert_not @review.reload.unified_submitted?
  end

  test "reverting from the page rejects the project and claws the coins" do
    user = @project.user
    before = user.coins

    sign_in_as(@admin)
    post revert_review_unified_review_path(@review), params: { reason: "The repo is empty." }

    assert_redirected_to review_unified_review_path(@review)
    assert @project.reload.rejected?
    assert @review.reload.reverted?
    assert_equal before - LedgerEntry::COIN_VALUES["approved"], user.reload.coins
  end

  test "a revert without a reason does nothing" do
    sign_in_as(@admin)
    post revert_review_unified_review_path(@review), params: { reason: "  " }

    assert @project.reload.approved?
  end

  test "an overlong reason is refused, not crashed on" do
    sign_in_as(@admin)
    post revert_review_unified_review_path(@review), params: { reason: "x" * 2_001 }

    assert @project.reload.approved?

    post return_review_review_unified_review_path(@review), params: { reason: "x" * 2_001 }

    assert_not ReviewReturn.exists?
  end

  def ysws_url = airtable_url("/v0/appYsws/#{ERB::Util.url_encode('YSWS Project Submission')}")

  def unexported_round(user: nil, title: "Silksong Tracker")
    project = create_shipped_project(user: user, title: title, hackatime_names: %w[alpha])
    record_ship_hours(project, seconds: 10 * 3600)
    project.approve!(reviewer: @reviewer, message: "Good.", justification: nil,
                     hours: project.next_hour_review(reviewer: @reviewer))
    project.reload.hour_reviews.sole
  end

  test "an admin finds an approval that never reached Airtable and re-exports it" do
    review = unexported_round
    stub_airtable(ysws_url, { "records" => [ { "id" => "recNew" } ] })

    sign_in_as(@admin)
    get review_unified_reviews_path(tab: "not_exported", view: "gallery")
    assert_response :success
    assert_includes response.body, "Not exported (1)"
    assert_select "tbody td", text: "Silksong Tracker"
    assert_select "a[href=?]", review_unified_review_path(review), count: 0
    File.write(Rails.root.join("tmp/screenshots/unified_review_not_exported.html"), response.body)

    with_ysws { post reexport_review_unified_review_path(review) }

    assert_redirected_to review_unified_reviews_path(tab: "not_exported")
    assert_equal "recNew", review.reload.airtable_record_id
    assert AdminAction.exists?(actor: @admin, target: review.project, action: "unified_review.reexport")
  end

  test "a re-export Airtable refuses leaves the round on the tab" do
    review = unexported_round
    stub_airtable(ysws_url, {}, status: 503)

    sign_in_as(@admin)
    assert_no_difference -> { AdminAction.count } do
      with_ysws { post reexport_review_unified_review_path(review) }
    end

    assert_redirected_to review_unified_reviews_path(tab: "not_exported")
    assert_match(/Airtable/, flash[:alert])
    assert_not review.reload.exported?
  end

  test "an approval with no export can be reverted from the tab" do
    review = unexported_round

    sign_in_as(@admin)
    post revert_review_unified_review_path(review), params: { reason: "The repo is empty." }

    assert_redirected_to review_unified_reviews_path(tab: "not_exported")
    assert review.reload.reverted?
    assert review.project.reload.rejected?
  end

  test "a round whose payout is held can't be re-exported" do
    review = unexported_round
    review.project.update_column(:released_at, nil)

    sign_in_as(@admin)
    get review_unified_reviews_path(tab: "not_exported")
    assert_select "a[href=?], form[action=?]", reexport_review_unified_review_path(review),
                  reexport_review_unified_review_path(review), count: 0
    assert_select "tbody td", text: /Payout held/

    with_ysws { post reexport_review_unified_review_path(review) }

    assert_match(/held/, flash[:alert])
    assert_not review.reload.exported?
  end

  test "a paid round can still be re-exported after the project was reshipped" do
    review = unexported_round
    review.project.ship!(actor: review.project.user)
    stub_airtable(ysws_url, { "records" => [ { "id" => "recNew" } ] })

    sign_in_as(@admin)
    get review_unified_reviews_path(tab: "not_exported")
    assert_select "tbody td", text: /Payout held/, count: 0
    File.write(Rails.root.join("tmp/screenshots/unified_review_reshipped_reexport.html"), response.body)

    with_ysws { post reexport_review_unified_review_path(review) }

    assert_equal "recNew", review.reload.airtable_record_id
  end

  test "a revert that loses a race after deleting the Airtable row still clears the round's record id" do
    stub_request(:delete, record_url).to_return do
      Project.find(@project.id).revert!(actor: create_user(admin: true), reason: "Reverted in another tab.")
      { status: 200, body: { id: "recExp", deleted: true }.to_json, headers: { "Content-Type" => "application/json" } }
    end

    sign_in_as(@admin)
    with_ysws do
      post revert_review_unified_review_path(@review), params: { reason: "The repo is empty.", remove_airtable: "1" }
    end

    assert_match(/already reverted/, flash[:alert])
    assert @review.reload.reverted?
    assert_nil @review.airtable_record_id
  end

  test "a revert aimed at a round that's no longer the latest leaves the older approval alone" do
    older = unexported_round
    project = older.project
    newer = project.hour_reviews.create!(older.attributes.except("id", "created_at", "updated_at", "airtable_record_id", "ship_snapshot_id"))
    assert project.revert!(actor: @admin, reason: "First.", round_id: newer.id)

    assert_not project.reload.revert!(actor: @admin, reason: "Second click.", round_id: newer.id)
    assert_not older.reload.reverted?
  end

  test "a plain admin can't re-export their own project's round" do
    review = unexported_round(user: @admin)

    sign_in_as(@admin)
    with_ysws { post reexport_review_unified_review_path(review) }

    assert_equal "You can't change the review of your own project.", flash[:alert]
    assert_not review.reload.exported?
  end

  def corrected_project(user: nil)
    project = create_shipped_project(user: user, hackatime_names: %w[alpha])
    record_ship_hours(project, seconds: 10 * 3600)
    project.approve!(reviewer: @reviewer, message: "Good.", justification: nil,
                     hours: project.next_hour_review(reviewer: @reviewer))
    project.reload.hour_reviews.sole.tap do |review|
      review.update!(airtable_record_id: "recExp", exported_at: Time.current)
    end
  end

  test "an admin corrects the approved hours with a reason, and Airtable gets the new figure" do
    review = corrected_project
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@admin)
    with_ysws do
      post correct_hours_review_unified_review_path(review), params: { approved_hours: "4", reason: "  " }
      assert_equal "A correction needs a reason.", flash[:alert]
      assert_equal 10.0, review.reload.approved_hours

      post correct_hours_review_unified_review_path(review), params: { approved_hours: "4", reason: "Typo." }
      assert_equal "Write a reason for the member too.", flash[:alert]
      assert_equal 10.0, review.reload.approved_hours

      post correct_hours_review_unified_review_path(review),
           params: { approved_hours: "4", reason: "Typed 10 for 1.0.", member_reason: "A typing mistake." }
    end

    assert_redirected_to review_unified_review_path(review)
    assert_equal 4.0, review.reload.approved_hours
    assert_equal @admin, review.corrected_by
    assert_requested :patch, record_url do |request|
      JSON.parse(request.body).dig("fields", "Optional - Override Hours Spent") == 4.0
    end
  end

  test "a round already submitted to Unified is corrected, re-paid, and the admin is told to change the Unified record" do
    review = corrected_project
    review.update!(unified_submitted_at: Time.current, unified_submitted_by_id: @admin.id)
    project, member = review.project, review.project.user
    stub_airtable(record_url, { id: "recExp", fields: {} })
    assert_equal ShopItem.coins_for_hours(10.0), LedgerEntry.where(user: member, source: project).sum(:coins)

    sign_in_as(@admin)
    get review_unified_review_path(review)
    assert_select "form[action=?]", correct_hours_review_unified_review_path(review)
    assert_select "section, div", text: /Correct the hours.*Unified DB record/m
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/unified_review_correct_submitted.html"), response.body)

    with_ysws do
      post correct_hours_review_unified_review_path(review),
           params: { approved_hours: "4", reason: "Typed 10 for 1.0.", member_reason: "A typing mistake." }
    end

    assert_redirected_to review_unified_review_path(review)
    assert_match(/Unified DB record/, flash[:notice])
    assert_equal 4.0, review.reload.approved_hours
    assert_equal ShopItem.coins_for_hours(4.0), LedgerEntry.where(user: member, source: project).sum(:coins)
    assert_requested :patch, record_url do |request|
      JSON.parse(request.body).dig("fields", "Optional - Override Hours Spent") == 4.0
    end
    assert member.notifications.exists?(title: "We corrected the approved hours on #{project.title}")
    assert AdminAction.where(target: project, action: "hour_review.correct").last.details["unified_submitted"]
    assert_match(/Unified DB record/, project.events.where(kind: :hours).last.body)
  end

  test "a reverted round still can't be corrected" do
    review = corrected_project
    review.update_columns(reverted_at: Time.current)

    sign_in_as(@admin)
    with_ysws do
      post correct_hours_review_unified_review_path(review),
           params: { approved_hours: "4", reason: "Typed 10 for 1.0.", member_reason: "A typing mistake." }
    end

    assert flash[:alert].present?
    assert_equal 10.0, review.reload.approved_hours
    assert_not_requested :patch, record_url
  end

  test "a correction Airtable refuses changes nothing here" do
    review = corrected_project
    stub_airtable(record_url, {}, status: 503)

    sign_in_as(@admin)
    with_ysws do
      post correct_hours_review_unified_review_path(review),
           params: { approved_hours: "4", reason: "Typed 10 for 1.0.", member_reason: "A typing mistake." }
    end

    assert_match(/Airtable couldn't be updated/, flash[:alert])
    assert_equal 10.0, review.reload.approved_hours
  end

  test "a plain admin can't correct, revert, submit, return or message on their own project's round" do
    review = corrected_project(user: @admin)
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@admin)
    assert_no_difference -> { AdminAction.count } do
      assert_no_difference -> { ProjectEvent.count } do
        with_ysws do
          post correct_hours_review_unified_review_path(review),
               params: { approved_hours: "40", reason: "More.", member_reason: "More." }
          assert_equal "You can't change the review of your own project.", flash[:alert]
          post revert_review_unified_review_path(review), params: { reason: "No." }
          post submit_review_unified_review_path(review)
          post return_review_review_unified_review_path(review), params: { reason: "No." }
          post message_review_unified_review_path(review), params: { recipient: "submitter", text: "Hi." }
        end
      end
    end

    assert_redirected_to review_unified_review_path(review)
    assert_equal "You can't change the review of your own project.", flash[:alert]
    review.reload
    assert_nil review.open_return
    assert_equal 10.0, review.approved_hours
    assert_not review.reverted?
    assert_not review.unified_submitted?
    assert_not_requested :patch, record_url
  end

  test "a reverted round cannot be submitted to the Unified DB" do
    @review.update!(reverted_at: Time.current, reverted_by_id: @admin.id)

    sign_in_as(@admin)
    with_ysws { post submit_review_unified_review_path(@review) }

    assert_redirected_to review_unified_review_path(@review)
    assert_not @review.reload.unified_submitted?
    assert_not_requested :patch, record_url
  end

  test "a submitted round that was later reverted is listed only under Reverted" do
    @review.update!(unified_submitted_at: 1.hour.ago, reverted_at: Time.current, reverted_by_id: @admin.id)

    sign_in_as(@admin)
    get review_unified_reviews_path(tab: "submitted")

    assert_response :success
    File.write(Rails.root.join("tmp/screenshots/unified_review_tabs.html"), response.body)
    assert_includes response.body, "Submitted (0)"
    assert_includes response.body, "Reverted (1)"
    assert_includes response.body, "Awaiting second pass (0)"
    assert_equal :reverted, @review.reload.state
  end

  test "returning opens a return and logs it internally" do
    sign_in_as(@admin)
    post return_review_review_unified_review_path(@review),
         params: { reason: "The justification is one word." }

    assert_redirected_to review_unified_review_path(@review)
    open_return = @review.reload.open_return
    assert_equal "The justification is one word.", open_return.reason
    assert_equal @admin.id, open_return.requested_by_id
    assert @project.events.internal.exists?(kind: :returned)
    assert @project.reload.approved?, "a return never touches the verdict"
  end

  # A round the reviewer approved at 8h of 10h, with every written field filled in, returned by the admin.
  def returned_review(approved_seconds: 8 * 3600)
    project = create_shipped_project(hackatime_names: %w[alpha])
    record_ship_hours(project, seconds: 10 * 3600)
    round = project.next_hour_review(reviewer: @reviewer)
    round.assign_attributes(approved_seconds: approved_seconds, technical_features: "Canvas redraw.",
                            justification: ("Two hours were idle." if approved_seconds != 10 * 3600))
    project.approve!(reviewer: @reviewer, message: "Good.", justification: "Commits match the hours.", hours: round)
    review = project.reload.hour_reviews.sole
    review.update!(airtable_record_id: "recExp", exported_at: Time.current)
    ReviewReturn.create!(hour_review: review, requested_by: @admin, reason: "Too thin.")
    review
  end

  def written(review, **changes)
    { technical_features: "Canvas redraw.", approval_justification: "Commits match the hours.",
      adjustment_reason: review.justification, alternate_tracking: "" }.merge(changes)
  end

  def resolve_return(review, **changes)
    with_ysws { patch review_return_path(review.open_return), params: { review_return: written(review, **changes) } }
  end

  def assert_patched_fields(expected)
    assert_requested(:patch, record_url) { |request| JSON.parse(request.body)["fields"] == expected }
  end

  test "the reviewer sees every field they wrote and saves a change to one of them" do
    review = returned_review
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@reviewer)
    get review_root_path
    assert_select "a", text: review.project.title

    get review_project_path(review.project)

    assert_select "blockquote", text: /Too thin\./
    assert_select "textarea[name='review_return[technical_features]']", text: "Canvas redraw."
    assert_select "textarea[name='review_return[approval_justification]']", text: "Commits match the hours."
    assert_select "textarea[name='review_return[adjustment_reason]']", text: "Two hours were idle."
    assert_select "textarea[name='review_return[alternate_tracking]']", text: ""
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/review_return_form.html"), response.body)

    resolve_return(review, technical_features: "Incremental canvas redraw with dirty rectangles.")

    assert_redirected_to review_project_path(review.project)
    assert_nil review.reload.open_return
    assert_equal "Incremental canvas redraw with dirty rectangles.", review.technical_features
    assert_patched_fields(Airtable::YswsRow::TECHNICAL_FIELD => "Incremental canvas redraw with dirty rectangles.")

    note = @admin.notifications.sole
    assert_equal "#{@reviewer.display_name} answered the return on #{review.project.title}", note.title
    assert_equal "Updated: Technical features", note.body
    assert_equal review_unified_review_path(review), note.path
  end

  test "a return on a round already submitted to Unified says the Unified record needs a manual update" do
    review = returned_review
    review.update!(unified_submitted_at: Time.current, unified_submitted_by_id: @admin.id)
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@reviewer)
    get review_project_path(review.project)
    assert_select "section, div", text: /Returned by an admin.*Unified DB record/m

    resolve_return(review, technical_features: "Dirty rectangle redraw.")

    assert_match(/Unified DB record/, flash[:notice])
    assert_equal "Updated: Technical features. #{HourReview::UNIFIED_NOTE}", @admin.notifications.sole.body
    assert_match(/Unified DB record/, review.project.events.where(kind: :justified).last.body)

    review.review_returns.delete_all
    sign_in_as(@admin)
    get review_unified_review_path(review)
    assert_select "section, div", text: /Return to the reviewer.*Unified DB record/m
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/unified_review_return_submitted.html"), response.body)
  end

  test "a corrected adjustment reason rewrites the deflation cell" do
    review = returned_review
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@reviewer)
    resolve_return(review, adjustment_reason: "Two hours were spent on an unrelated repo.")

    assert_equal "Two hours were spent on an unrelated repo.", review.reload.justification
    assert_requested(:patch, record_url) do |request|
      fields = JSON.parse(request.body)["fields"]
      fields.keys == [ Airtable::YswsRow::DEFLATION_FIELD ] &&
        fields.values.sole.include?("Reviewer adjustment: 8.00h of 10.00h reviewed approved (-2.00h): " \
                                    "Two hours were spent on an unrelated repo.")
    end
  end

  test "a round approved at the computed hours has no adjustment reason to edit" do
    review = returned_review(approved_seconds: 10 * 3600)

    sign_in_as(@reviewer)
    get review_project_path(review.project)

    assert_select "textarea[name='review_return[technical_features]']"
    assert_select "textarea[name='review_return[adjustment_reason]']", count: 0
  end

  test "an admin's corrected hour justification replaces the line in the additional cell and keeps the rest" do
    review = returned_review
    cell = "[SHIP REVIEW]\nDecided: 2026-10-01T00:00:00Z\nReviewer: Maker (UR1)\n" \
           "Hour justification: Commits match the hours.\nSecond line.\n\n" \
           "[INTEGRITY CHECK]\nOutcome: passed\n\n[LINKS]\nhand-edited note"
    stub_airtable(record_url, { id: "recExp", fields: { Airtable::YswsRow::ADDITIONAL_FIELD => cell } })

    sign_in_as(@admin)
    resolve_return(review, approval_justification: "Commits and the timelapse match.\r\nDemo checked.")

    assert_nil review.reload.open_return
    assert_patched_fields(
      Airtable::YswsRow::ADDITIONAL_FIELD =>
        "[SHIP REVIEW]\nDecided: 2026-10-01T00:00:00Z\nReviewer: Maker (UR1)\n" \
        "Hour justification: Commits and the timelapse match.\nDemo checked.\n\n" \
        "[INTEGRITY CHECK]\nOutcome: passed\n\n[LINKS]\nhand-edited note"
    )
    assert_equal "Hour justification: Commits and the timelapse match.\nDemo checked.",
                 Airtable::YswsRow.new(review).hour_justification_line
  end

  test "a corrected alternate tracking method is written to its own cell" do
    review = returned_review
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@reviewer)
    resolve_return(review, alternate_tracking: "Timelapses cover the soldering.")

    assert_equal "Timelapses cover the soldering.", review.reload.alternate_tracking
    assert_patched_fields(Airtable::YswsRow::ALTERNATE_TRACKING_FIELD => "Timelapses cover the soldering.")
  end

  test "a return isn't resolved by a blank required field or by no change at all" do
    review = returned_review

    sign_in_as(@reviewer)
    resolve_return(review, technical_features: " ")
    assert_equal "Technical features can't be blank.", flash[:alert]
    resolve_return(review, adjustment_reason: "")
    assert_equal "Adjustment reason can't be blank.", flash[:alert]
    resolve_return(review)
    assert_equal "You haven't changed anything. Edit at least one field before saving.", flash[:alert]

    assert review.reload.open_return
    assert_not_requested :patch, record_url
  end

  test "a round with no hour justification on record is resolved without writing one" do
    review = returned_review
    review.project.events.where(kind: :justified).delete_all
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@reviewer)
    get review_project_path(review.project)
    assert_select "textarea[name='review_return[approval_justification]']:not([required])", text: ""
    assert_select "textarea[name='review_return[technical_features]'][required]"

    resolve_return(review, technical_features: "Dirty rectangle redraw.", approval_justification: "")

    assert_nil review.reload.open_return
    assert_patched_fields(Airtable::YswsRow::TECHNICAL_FIELD => "Dirty rectangle redraw.")
  end

  test "an hour justification that is on record can't be blanked" do
    review = returned_review

    sign_in_as(@reviewer)
    resolve_return(review, approval_justification: "")

    assert_equal "Hour justification can't be blank.", flash[:alert]
    assert review.reload.open_return
  end

  test "stored text with CRLF line endings that is submitted untouched isn't a change" do
    review = returned_review
    review.update_columns(technical_features: "Line one.\r\nLine two.", justification: "Idle.\r\nTwo hours.")

    sign_in_as(@reviewer)
    resolve_return(review, technical_features: "Line one.\r\nLine two.", adjustment_reason: "Idle.\r\nTwo hours.")

    assert_equal "You haven't changed anything. Edit at least one field before saving.", flash[:alert]
    assert review.reload.open_return
    assert_not_requested :patch, record_url
  end

  test "clearing an optional alternate tracking method empties its cell" do
    review = returned_review
    review.update_columns(alternate_tracking: "Timelapses cover the soldering.")
    stub_airtable(record_url, { id: "recExp", fields: {} })

    sign_in_as(@reviewer)
    resolve_return(review, alternate_tracking: "")

    assert_redirected_to review_project_path(review.project)
    assert_nil review.reload.alternate_tracking
    assert_nil review.open_return
    assert_patched_fields(Airtable::YswsRow::ALTERNATE_TRACKING_FIELD => nil)
    assert review.project.events.where(kind: :justified)
                 .exists?(body: "Corrected after a return: Alternate tracking: removed")
    assert_equal "Updated: Alternate tracking", @admin.notifications.sole.body
  end

  test "another reviewer cannot resolve someone else's return" do
    review = returned_review

    sign_in_as(create_reviewer)
    resolve_return(review, technical_features: "Mine now.")

    assert_response :not_found
    assert review.reload.open_return
  end

  test "a message to the submitter shows on their project page; one to the reviewer stays internal" do
    sign_in_as(@admin)
    post message_review_unified_review_path(@review),
         params: { recipient: "submitter", text: "Your demo link 404s." }
    assert_redirected_to review_unified_review_path(@review)
    post message_review_unified_review_path(@review),
         params: { recipient: "reviewer", text: "Check the demo again." }

    assert_equal "Your demo link 404s.", @project.events.shared.where(kind: :commented).sole.body
    assert_includes @project.events.internal.where(kind: :commented).sole.body, "Check the demo again."

    sign_in_as(@project.user)
    get project_path(@project)
    assert_select "body", text: /Your demo link 404s\./
    assert_select "body", text: /left a comment/
    assert_select "body", text: /left a private comment/, count: 0
    assert_select "body", text: /Check the demo again/, count: 0
    assert @project.user.notifications.message.exists?
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/reviewer_message_on_project.html"), response.body)
  end
end
