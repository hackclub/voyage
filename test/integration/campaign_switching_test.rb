# frozen_string_literal: true

require "test_helper"

# Ways switching could go wrong: a ship counting for the campaign active at approval instead of at shipping, a paused
# campaign never finishing, a ship made with nothing active counting later, a devlog or circuit week from a pause
# counting after the resume, a pause breaking a saved circuit streak, and pausing someone else's campaign.
class CampaignSwitchingTest < ActionDispatch::IntegrationTest
  setup do
    @user = connected_user(username: "bramric")
    @quicksand = create_published_campaign(region_id: WorldMap.region_id("quicksand-island"), title: "Sandcastles")
    @ferris = create_published_campaign(region_id: WorldMap.region_id("ferris-city"), title: "Lost-and-found")
    sign_in_as @user
  end

  def start(campaign)
    post campaign_enrollments_path, params: { campaign_id: campaign.id }
    @user.campaign_enrollments.active.find_by!(campaign: campaign)
  end

  def save(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/#{name}.html"), response.body)
  end

  test "a later island starts without finishing the first, and pausing leaves nothing active" do
    run = start(@ferris)
    post pause_campaign_enrollment_path(run)
    assert_redirected_to map_region_path(@ferris.region_id)
    assert run.reload.parked?

    get overview_path
    assert_select ".campaign-summary", text: /No active campaign/
    assert_select ".campaign-summary a", count: 2
    save "campaign-switching-home"

    post pause_campaign_enrollment_path(run)
    assert_equal "Lost-and-found isn't your active campaign.", flash[:alert]
    assert_equal 1, run.pauses.count

    start(@ferris)
    assert_equal "You resumed Lost-and-found!", flash[:notice]
    assert run.pauses.sole.ended_at.present?
  end

  test "someone else's campaign can't be paused" do
    other = CampaignEnrollment.start!(user: create_user, campaign: @ferris)
    post pause_campaign_enrollment_path(other)
    assert_response :not_found
    assert other.reload.active?
  end

  test "a ship counts for the campaign it was shipped on, and can finish it while paused" do
    first = start(@quicksand)
    first.step_completions.create!(campaign_step: @quicksand.steps.first)
    project = create_shipped_project(user: @user)
    second = start(@ferris)

    release_project(project)

    assert first.reload.completed?
    assert_empty second.reload.step_actions
    assert second.active?
  end

  test "a ship made with no active campaign counts for none, even after one is resumed" do
    run = start(@quicksand)
    post pause_campaign_enrollment_path(run)
    project = create_shipped_project(user: @user)
    start(@quicksand)

    release_project(project)
    assert_empty run.reload.step_actions
  end

  test "a devlog from a pause doesn't count when it's edited after the resume" do
    @quicksand.steps.first.update!(kind: :write_devlogs, requirement: 2)
    run = start(@quicksand)
    project = create_project(user: @user)
    post pause_campaign_enrollment_path(run)
    travel 1.minute
    devlog = create_devlog(project, media: [ screenshot_upload ])
    travel 1.minute
    start(@quicksand)

    devlog.reload.update!(body: "Rewrote the part about the streak count so it's clearer.")
    assert_empty run.reload.step_actions

    travel 1.minute
    create_devlog(project, media: [ screenshot_upload ])
    assert_equal 1, run.reload.step_actions.count
  end

  test "circuit weeks count for the campaign active when they ended, and a pause keeps the streak" do
    step = @quicksand.steps.first
    step.update!(kind: :circuit_streak, requirement: 2, min_members: 2)
    mate = connected_user
    circuit = create_circuit(@user, mate)
    monday = CircuitWeek.current_starts_on.in_time_zone("UTC")
    week = ->(offset, status) do
      circuit.weeks.create!(starts_on: monday.to_date + 7 * offset, status: status, coins_per_member: 5).tap do |w|
        [ @user, mate ].each { w.members.create!(user: it, approved_at: Time.current) }
      end
    end
    record = ->(w) do
      Campaigns::Progress.record!(user: @user, kind: :circuit_streak, subject: w,
                                  enrollment: CampaignEnrollment.active_at(@user, w.ends_at))
    end

    travel_to monday + 1.hour
    run = CampaignEnrollment.start!(user: @user, campaign: @quicksand)
    travel_to monday + 7.days + 1.hour
    record.(week.(0, :completed))
    assert_equal 1, run.reload.progress_on(step)

    run.pause!
    travel_to monday + 21.days + 1.hour
    record.(week.(1, :completed))
    week.(2, :missed)
    CampaignEnrollment.start!(user: @user, campaign: @quicksand)
    assert_equal 1, run.reload.progress_on(step)
    assert_equal 1, run.step_actions.count

    travel_to monday + 28.days + 1.hour
    last = week.(3, :completed)
    CampaignEnrollment.start!(user: @user, campaign: @ferris)
    record.(last)
    assert run.reload.done?(step), "the week ended before the switch"
  end
end
