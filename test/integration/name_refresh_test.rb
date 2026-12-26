# frozen_string_literal: true

require "test_helper"

class NameRefreshTest < ActionDispatch::IntegrationTest
  setup do
    @user = sign_in_as create_user(first_name: "Local", last_name: "NK")
    @project = create_project(user: @user)
    ActionController::Base.allow_forgery_protection = true
  end

  teardown { ActionController::Base.allow_forgery_protection = false }

  test "refreshing a name returns to the project without resetting the session" do
    get project_path(@project)
    assert_select "dialog#project-last-name-dialog button[form=name-refresh][name=origin][value=?]", project_path(@project)
    session_before = session.id.to_s

    refresh(@user, family_name: "Lovelace")

    assert_redirected_to project_path(@project)
    assert_equal session_before, session.id.to_s
    assert_equal "Lovelace", @user.reload.last_name
    assert_not @user.last_name_incomplete?
    follow_redirect!
    assert_match(/Name refreshed/, flash[:notice])
  end

  test "a name that is still flagged keeps the shipping restriction" do
    stub_hca_me({ "first_name" => "Local", "last_name" => "NK",
                  "addresses" => [ { "primary" => true, "last_name" => "Lovelace" } ] })
    refresh(@user, family_name: "NK")

    assert_redirected_to project_path(@project)
    assert @user.reload.last_name_incomplete?
    follow_redirect!
    assert_match(/still shows a short last name/, flash[:alert])
  end

  test "refresh uses the current Auth profile when the OAuth claim is old" do
    stub_hca_me({ "first_name" => "Local", "last_name" => "Lovelace" })

    refresh(@user, family_name: "NK")

    assert_redirected_to project_path(@project)
    assert_equal "Lovelace", @user.reload.last_name
    assert_not @user.last_name_incomplete?
  end

  test "a different Auth account cannot switch the session or update either user" do
    other = create_user(first_name: "Other", last_name: "Person")
    session_before = session.id.to_s

    refresh(other, family_name: "Changed")

    assert_redirected_to project_path(@project)
    assert_equal session_before, session.id.to_s
    assert_equal "NK", @user.reload.last_name
    assert_equal "Person", other.reload.last_name
    follow_redirect!
    assert_match(/same Hack Club Auth account/, flash[:alert])
  end

  test "checking the profile updates the signed-in user's name without signing in again" do
    stub_hca_me({ "id" => @user.hca_id, "first_name" => "Local", "last_name" => "Lovelace" })
    get project_path(@project)
    token = css_select('meta[name="csrf-token"]').first["content"]
    session_before = session.id.to_s

    post name_refresh_path, headers: { "X-CSRF-Token" => token }, as: :json

    assert_response :success
    assert_equal "updated", response.parsed_body["status"]
    assert_equal "Lovelace", @user.reload.last_name
    assert_equal session_before, session.id.to_s
  end

  test "checking a different profile or an expired token requires reconnecting" do
    @user.reload
    stub_hca_me({ "id" => "another-user", "last_name" => "Lovelace" })
    assert_equal :reauth, @user.refresh_profile_name!
    assert_equal "NK", @user.reload.last_name

    stub_hca_me(status: 401)
    assert_equal :reauth, @user.refresh_profile_name!
    assert_equal "NK", @user.reload.last_name

    stub_hca_me(status: 503)
    assert_equal :unavailable, @user.refresh_profile_name!
    assert_equal "NK", @user.reload.last_name
  end

  test "an unchanged profile does not use the shipping address name" do
    @user.reload
    stub_hca_me({ "id" => @user.hca_id, "first_name" => "Local", "last_name" => "NK",
                  "addresses" => [ { "primary" => true, "last_name" => "Lovelace" } ] })

    assert_includes %i[unchanged updated], @user.refresh_profile_name!
    assert_equal "NK", @user.reload.last_name
    assert_equal :unchanged, @user.refresh_profile_name!
  end

  private

  def refresh(auth_user, family_name:)
    get project_path(@project)
    token = css_select("form#name-refresh input[name=authenticity_token]").first["value"]
    OmniAuth.config.mock_auth[:hack_club] = hack_club_auth_hash(
      uid: auth_user.hca_id, email: auth_user.email, name: auth_user.name, family_name: family_name
    )
    post "/auth/hack_club?name_refresh=1", params: { authenticity_token: token, origin: project_path(@project) }
    follow_redirect!
  end
end
