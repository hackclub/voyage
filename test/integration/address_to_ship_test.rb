# frozen_string_literal: true

require "test_helper"

class AddressToShipTest < ActionDispatch::IntegrationTest
  setup do
    @member = connected_user(address_line_1: nil)
    @project = create_project(user: @member)
    sign_in_as(@member)
  end

  def ship = post(ship_project_path(@project), params: { project: { used_tutorial: "false" } })

  test "a project can't ship until the owner has an address" do
    get project_path(@project)
    assert_select "a.project-ship[href='#ship']", count: 0
    assert_select "#ship-blockers", text: /doesn't have your shipping address/
    assert_select "#ship-blockers button[form=address-refresh][value=?]", project_path(@project)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/address_to_ship.html"), response.body)

    ship
    assert @project.reload.draft?
    assert_match(/shipping address/, flash[:alert])

    @member.update!(address_line_1: "1 Crossroads Way")
    get project_path(@project)
    assert_select "a.project-ship[href='#ship']"
    assert_select "#ship-blockers", text: /doesn't have your shipping address/, count: 0

    ship
    assert @project.reload.submitted?
  end

  test "a rejected project needs an address to be shipped again" do
    @member.update!(address_line_1: "1 Crossroads Way")
    ship
    @project.reload.reject!(reviewer: create_reviewer, reason: "Add a readme.")
    @member.update!(address_line_1: nil)

    post ship_project_path(@project), params: { project: { used_tutorial: "false", reship_summary: "Added a readme." } }

    assert @project.reload.rejected?
    assert_match(/shipping address/, flash[:alert])
  end

  test "a newcomer without an address finishes the tutorial and starts a real project" do
    stickers = create_tutorial_reward
    newcomer = sign_in_as create_user(tour_seen_at: nil, address_line_1: nil)

    post projects_path, params: { project: { title: "Practice project", description: "Just the tutorial." } }
    practice = newcomer.projects.sole
    get project_path(practice)
    assert_select "form[action=?] button", ship_project_path(practice), text: "Ship"
    assert_no_match(/doesn't have your shipping address/, response.body)

    post ship_project_path(practice)
    assert practice.reload.approved?

    post shop_orders_path, params: { item_id: stickers.id, region: "usa", quantity: 1, address_confirm: "1" }
    assert_equal stickers, newcomer.shop_orders.sole.shop_item
    assert_not_nil newcomer.reload.tour_seen_at

    get new_project_path
    assert_response :success
    assert_difference -> { newcomer.projects.real.count } do
      post projects_path, params: { project: { title: "Lantern", description: "A lamp.", project_type: "software" } }
    end
  end

  test "skipping the practice project works without an address" do
    newcomer = sign_in_as create_user(tour_seen_at: nil, address_line_1: nil)

    post tutorial_project_path

    assert_redirected_to shop_path
    assert newcomer.tutorial_project.approved?
  end
end
