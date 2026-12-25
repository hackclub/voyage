# frozen_string_literal: true

require "test_helper"

# Ways switching could go wrong: a ship counting for the campaign active at approval instead of at shipping, a paused
# campaign never finishing, a ship made before joining a campaign counting later, a devlog or circuit week from another
# campaign counting after switching back, and switching away breaking a saved circuit streak.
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

  test "a later island starts without finishing the first, and switching back resumes it" do
    get overview_path
    assert_select ".campaign-summary", text: /No active campaign/
    assert_select ".campaign-summary a", count: 2
    save "campaign-switching-home"

    run = start(@ferris)
    start(@quicksand)
    assert run.reload.parked?
    assert_nil run.pauses.sole.ended_at

    start(@ferris)
    assert_equal "You resumed Lost-and-found!", flash[:notice]
    assert run.pauses.sole.ended_at.present?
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

  test "a ship made with no active campaign counts for none, even after one is started" do
    project = create_shipped_project(user: @user)
    run = start(@quicksand)

    release_project(project)
    assert_empty run.reload.step_actions
  end

  test "a devlog written on another campaign doesn't count when it's edited after switching back" do
    @quicksand.steps.first.update!(kind: :write_devlogs, requirement: 2)
    run = start(@quicksand)
    project = create_project(user: @user)
    start(@ferris)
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

  test "circuit weeks count for the campaign active when they ended, and switching keeps the streak" do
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

    CampaignEnrollment.start!(user: @user, campaign: @ferris)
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
