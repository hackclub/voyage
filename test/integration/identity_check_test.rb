# frozen_string_literal: true

require "test_helper"

class IdentityCheckTest < ActionDispatch::IntegrationTest
  setup do
    stub_hca_me({ "verification_status" => "pending", "ysws_eligible" => false })
    @member = sign_in_as create_user(name: "Quirrel", ysws_eligible: false, verification_status: "pending")
    @project = create_project(user: @member)
  end

  test "a member verified since their last sign-in can ship after checking again" do
    get project_path(@project)
    assert_select "#ship-blockers", text: /Shipping is locked until your identity is verified/
    assert_select "#ship-blockers form[action=?] button", identity_check_path
    save_body "locked"

    stub_hca_me({ "verification_status" => "verified", "ysws_eligible" => true })
    post identity_check_path, headers: { "Referer" => project_url(@project) }

    assert_redirected_to project_url(@project)
    assert @member.reload.can_ship?
    follow_redirect!
    assert_match(/verified/i, flash[:notice])
    assert_select "#ship-blockers", text: /Shipping is locked/, count: 0
    assert_select "#ship-blockers form[action=?]", identity_check_path, count: 0
    save_body "unlocked"
  end

  test "an ID still in review stays locked and says so" do
    post identity_check_path, headers: { "Referer" => project_url(@project) }

    assert_redirected_to project_url(@project)
    assert_not @member.reload.can_ship?
    assert_match(/still reviewing/i, flash[:alert])
  end

  test "a verified ID that is not eligible stays locked and says so" do
    stub_hca_me({ "verification_status" => "verified", "ysws_eligible" => false })
    post identity_check_path, headers: { "Referer" => project_url(@project) }

    assert_redirected_to project_url(@project)
    assert_not @member.reload.can_ship?
    assert_match(/verified your ID, but/, flash[:alert])
  end

  test "a rejected token asks the member to sign in again" do
    stub_hca_me(status: 401)
    post identity_check_path, headers: { "Referer" => project_url(@project) }

    assert_redirected_to project_url(@project)
    assert_not @member.reload.can_ship?
    assert_nil @member.hca_access_token
    assert_match(/sign out/i, flash[:alert])
  end

  test "the button is not offered for a single-letter last name" do
    @member.update_columns(ysws_eligible: true, last_name: "Q")

    get project_path(@project)

    assert_select "#ship-blockers", text: /last name.*looks like initials/
    assert_select "#ship-blockers form[action=?]", identity_check_path, count: 0
  end

  private

  def save_body(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots/identity-check"))
    File.write(Rails.root.join("tmp/screenshots/identity-check/#{name}.html"), response.body)
  end
end
