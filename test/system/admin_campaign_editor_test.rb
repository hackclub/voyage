# frozen_string_literal: true

require "application_system_test_case"

class AdminCampaignEditorTest < ApplicationSystemTestCase
  setup do
    @campaign = Campaign.create!(region_id: 1, title: "The Kiverian Road", description: "A road.",
                                 steps_attributes: [
                                   { position: 1, kind: "ship_project", requirement: 1, descriptor: "Ship a game" },
                                   { position: 2, kind: "write_devlogs", requirement: 2, descriptor: "Write it up" }
                                 ])
    sign_in_as create_user(admin: true)
  end

  test "a new path and a step moved onto it save in one submit" do
    visit edit_admin_campaign_path(@campaign)
    assert_no_selector ".trail-branch"
    assert_no_selector ".trail-inspector__problems li"

    find(".trail-node", text: "Ship a game").click
    select "Write devlogs", from: "Action"
    assert_selector ".trail-inspector__problems", text: "at least one ship-a-project step"
    select "Ship a project", from: "Action"
    assert_no_selector ".trail-inspector__problems li"

    click_on "Add fork"
    assert_selector ".trail-branch", count: 2
    assert_no_button "Add fork"
    fill_in "Path name", with: "The low road"
    find(".trail-node", text: "Unnamed path").click
    fill_in "Path name", with: "The high road"
    assert_selector ".trail-inspector__problems", text: "The low road has no steps."

    find(".trail-node", text: "Write it up").click
    assert_field "Title", with: "Write it up"
    click_on "Down"
    within(".trail-branch", text: "The low road") { assert_selector ".trail-step", text: "Write it up" }
    assert_no_selector ".trail-inspector__problems", text: "The low road has no steps"
    page.execute_script("window.scrollTo(0, 0)")
    screenshot "admin_campaign_form_top"
    page.execute_script("document.querySelector('.trail-editor').scrollIntoView({ block: 'start' })")
    screenshot "admin_campaign_trail_editor"

    find(".trail-node", text: "The high road").click
    click_on "Delete path"
    assert_no_selector ".trail-node", text: "The high road"
    assert_selector ".trail-inspector__problems", text: "A fork needs at least two paths."

    click_on "Save campaign"
    assert_text "Campaign saved."
    path = @campaign.reload.paths.sole
    assert_equal "The low road", path.name
    assert_equal [ "Write it up" ], @campaign.steps_on(path).map(&:descriptor)
    assert_equal [ "Ship a game" ], @campaign.steps_before_fork.map(&:descriptor)
  end

  # Ways it could go wrong: a route left without a ship step, a single-path fork, an empty path,
  # two new steps sharing a form index so one is lost on save, a step without a title, a circuit step without
  # a size, or the old steps surviving next to the new ones.
  test "randomize replaces the trail with steps that save as a valid trail" do
    6.times do |run|
      visit edit_admin_campaign_path(@campaign)
      accept_confirm { click_on "Randomize" }
      assert_no_selector ".trail-inspector__problems li"
      shown = all(".trail-step:not([hidden])").size
      screenshot "admin_campaign_randomized_#{run}" if run < 2

      click_on "Save campaign"
      assert_text "Campaign saved."
      campaign = @campaign.reload
      assert_equal shown, campaign.steps.size
      assert_not_includes campaign.steps.map(&:descriptor), "Write it up"
      assert campaign.steps.all? { it.descriptor.present? && it.requirement >= 1 }
      assert campaign.steps.select(&:circuit_streak?).all? { it.min_members.between?(2, 5) }
      assert_not_equal 1, campaign.paths.size
      assert campaign.paths.all? { campaign.steps_on(it).any? }
      routes = campaign.forked? ? campaign.paths.map { campaign.route(it) } : [ campaign.route(nil) ]
      assert routes.all? { |route| route.any?(&:ship_project?) }
    end
  end

  test "the minimum circuit size shows only for a circuit streak step and saves with it" do
    visit edit_admin_campaign_path(@campaign)
    find(".trail-node", text: "Write it up").click
    assert_no_field "Minimum circuit size"

    select "Keep a circuit streak going", from: "Action"
    fill_in "Minimum circuit size", with: "3"
    assert_selector ".trail-node__kind", text: "Keep a circuit streak going ×2"
    screenshot "admin_campaign_circuit_streak_step"

    click_on "Save campaign"
    assert_text "Campaign saved."
    step = @campaign.steps.find_by!(descriptor: "Write it up")
    assert step.circuit_streak?
    assert_equal 3, step.min_members
  end

  test "the game, board size and target show only where a Fairgrounds step uses them" do
    visit edit_admin_campaign_path(@campaign)
    find(".trail-node", text: "Write it up").click
    assert_no_field "Game"

    select "Beat a Fairgrounds game", from: "Action"
    assert_select "Game", selected: "Any game"
    assert_selector "option[disabled]", text: "Crate Hold"
    assert_no_field "Max taps"

    select "Reach a target in a Fairgrounds game", from: "Action"
    assert_selector "option[disabled]", text: "Any game"
    select "Tide Pop", from: "Game"
    assert_no_field "Board size"
    select "Harbor Lights", from: "Game"
    select "Large", from: "Board size"
    fill_in "Max taps", with: "12"
    screenshot "admin_campaign_arcade_step"

    click_on "Save campaign"
    assert_text "Campaign saved."
    step = @campaign.steps.find_by!(descriptor: "Write it up")
    assert_equal [ "reach_arcade_target", "lights", "large", 12 ],
                 [ step.kind, step.arcade_game, step.arcade_variant, step.arcade_target ]

    visit admin_campaign_path(@campaign)
    assert_text "Harbor Lights (large), 12 taps max"
  end
end
