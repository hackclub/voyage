# frozen_string_literal: true

require "application_system_test_case"

class ReviewPanelResizeTest < ApplicationSystemTestCase
  setup do
    @project = create_shipped_project(title: "Greenpath Radio", hackatime_names: %w[radio])
    record_ship_hours(@project, seconds: 11_160)
    sign_in_as create_reviewer(name: "Hornet")
    page.current_window.resize_to(1440, 900)
  end

  test "the Decision panel keeps its dragged width until a double-click resets it" do
    visit review_project_path(@project)
    handle = find("[role=separator][aria-valuenow]")
    assert_equal 352, panel_width
    assert_equal "352", handle["aria-valuenow"]
    screenshot "review-page/panel-default"

    drag(handle, -150)
    assert_equal 502, panel_width
    screenshot "review-page/panel-wide"

    visit review_project_path(@project)
    assert_equal 502, panel_width

    drag(find("[role=separator][aria-valuenow]"), -600)
    assert_operator panel_width, :<=, evaluate_script("document.querySelector('.review-columns').clientWidth / 2")
    assert_no_page_overflow
    screenshot "review-page/panel-widest"

    find("[role=separator][aria-valuenow]").double_click
    assert_equal 352, panel_width
    visit review_project_path(@project)
    assert_equal 352, panel_width
  end

  test "arrow keys resize the panel, and a narrow window limits the saved width" do
    visit review_project_path(@project)
    find("[role=separator][aria-valuenow]").send_keys(:left, :left)
    assert_equal 384, panel_width
    assert_equal "384", find("[role=separator][aria-valuenow]")["aria-valuenow"]
    find("[role=separator][aria-valuenow]").send_keys(:home)
    assert_equal 320, panel_width
    screenshot "review-page/panel-narrow"
    find("[role=separator][aria-valuenow]").send_keys(:end)
    wide = panel_width

    page.current_window.resize_to(1100, 800)
    visit review_project_path(@project)
    assert_operator panel_width, :<, wide
    assert_no_page_overflow

    page.current_window.resize_to(800, 800)
    assert_no_selector "[role=separator]"
    assert_no_page_overflow
  end

  test "the handle resizes the right column while an hours deduction is in it" do
    admin = create_user(admin: true)
    @project.approve!(reviewer: admin, message: "Good.", justification: nil, hours: @project.next_hour_review(reviewer: admin))
    @project.store_integrity!(passed: true, deflate_seconds: 3600)
    @project.apply_integrity!(passed: true)
    sign_in_as admin
    visit review_project_path(@project)
    handle = find("[role=separator][aria-valuenow]")
    assert_equal "352", handle["aria-valuenow"]
    drag(handle, -100)
    assert_equal "452", handle["aria-valuenow"]
    assert_selector "section", text: "Hours deduction"
    screenshot "review-page/panel-deduction"
  end

  private

  def panel_width = evaluate_script("Math.round(document.querySelector('.review-decision').getBoundingClientRect().width)")

  def drag(handle, distance)
    page.driver.browser.action.move_to(handle.native).click_and_hold.move_by(distance, 0).release.perform
  end

  def assert_no_page_overflow
    assert_equal 0, evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
  end
end
