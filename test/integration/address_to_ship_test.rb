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
    assert_select "#ship-blockers", text: /no shipping address/
    assert_select "#ship-blockers button[form=address-refresh][value=?]", project_path(@project)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/address_to_ship.html"), response.body)

    ship
    assert @project.reload.draft?
    assert_match(/shipping address/, flash[:alert])

    @member.update!(address_line_1: "1 Crossroads Way")
    get project_path(@project)
    assert_select "a.project-ship[href='#ship']"
    assert_select "#ship-blockers", text: /no shipping address/, count: 0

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

  test "the practice project ships without an address" do
    newcomer = sign_in_as create_user(address_line_1: nil)
    practice = create_tutorial_project(newcomer, finished: false)

    post ship_project_path(practice)

    assert practice.reload.approved?
  end
end
