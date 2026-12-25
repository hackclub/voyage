# frozen_string_literal: true

require "application_system_test_case"

class CampaignSwitchingTest < ApplicationSystemTestCase
  test "a member pauses, starts another island and switches back" do
    quicksand = create_published_campaign(region_id: WorldMap.region_id("quicksand-island"), title: "Sandcastles")
    ferris = create_published_campaign(region_id: WorldMap.region_id("ferris-city"), title: "Lost-and-found")
    user = sign_in_as create_user(username: "bramric")
    CampaignEnrollment.start!(user: user, campaign: quicksand)

    visit "/map/#{quicksand.region_id}"
    screenshot "campaign-active"
    message = accept_confirm { click_on "Pause campaign" }
    assert_includes message, "nothing you do will count toward one"
    assert_text "Sandcastles is paused and your progress is saved."
    assert_button "Resume campaign"
    screenshot "campaign-paused"

    visit overview_path(book: "home")
    assert_text "No active campaign"
    assert_link "Sandcastles"
    assert_link "Lost-and-found"
    screenshot "campaign-none-active"

    visit "/map/#{ferris.region_id}"
    click_on "Start campaign"
    assert_text "You joined Lost-and-found!"

    visit "/map/#{quicksand.region_id}"
    message = accept_confirm { click_on "Resume campaign" }
    assert_equal "Heads up! You're switching campaigns from Lost-and-found to Sandcastles. Your progress on " \
                 "Lost-and-found will be saved, and any projects shipped for Lost-and-found will count toward " \
                 "Lost-and-found's progress. You can return to it anytime.", message
    assert_text "You resumed Sandcastles!"
    assert_equal quicksand, user.campaign_enrollments.active.sole.campaign
  end
end
