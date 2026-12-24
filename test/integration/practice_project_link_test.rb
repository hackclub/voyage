# frozen_string_literal: true

require "test_helper"

class PracticeProjectLinkTest < ActionDispatch::IntegrationTest
  setup do
    @user = connected_user
    @practice = create_tutorial_project(@user)
    @practice.hackatime_links.create!(hackatime_project_name: "boat")
    stub_hackatime_projects([ { name: "boat", total_seconds: 7200 }, { name: "raft", total_seconds: 3600 } ])
    sign_in_as(@user)
  end

  test "a new project takes a Hackatime project from the practice project" do
    @practice.hackatime_links.create!(hackatime_project_name: "raft")

    post projects_path, params: { project: { title: "Real boat", description: "Floats.",
                                             hackatime_project_names: [ "", "boat" ] } }

    project = @user.projects.real.sole
    assert_redirected_to project
    assert_equal %w[boat], link_names(project)
    assert_equal %w[raft], link_names(@practice)
  end

  test "an existing project takes a Hackatime project from the practice project" do
    project = create_project(user: @user, hackatime_names: [ "raft" ])

    patch project_path(project), params: { project: { hackatime_project_names: %w[raft boat] } }

    assert_redirected_to project
    assert_equal %w[boat raft], link_names(project)
    assert_empty link_names(@practice)
  end

  test "a project that fails to save leaves the practice project linked" do
    post projects_path, params: { project: { title: "", hackatime_project_names: %w[boat] } }

    assert_response :unprocessable_content
    assert_not @user.projects.real.exists?
    assert_equal %w[boat], link_names(@practice)
  end

  test "another member's practice project keeps its link" do
    other = create_tutorial_project(create_user)
    other.hackatime_links.create!(hackatime_project_name: "boat")

    post projects_path, params: { project: { title: "Real boat", description: "Floats.", hackatime_project_names: %w[boat] } }

    assert_equal %w[boat], link_names(@user.projects.real.sole)
    assert_equal %w[boat], link_names(other)
  end

  test "a Hackatime project linked to another real project is refused by name" do
    create_project(user: @user, title: "First", hackatime_names: [ "raft" ])

    post projects_path, params: { project: { title: "Second", description: "Drifts.", hackatime_project_names: %w[raft] } }

    assert_response :unprocessable_content
    assert_includes flash.now[:alert], "Hackatime project “raft” is already linked to First"
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/hackatime_link_refused.html"), response.body)
  end

  private

  def link_names(project) = project.hackatime_links.reload.map(&:hackatime_project_name).sort
end
