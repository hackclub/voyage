# frozen_string_literal: true

require "test_helper"

class DevlogEditTest < ActionDispatch::IntegrationTest
  setup do
    @user = connected_user
    @project = create_project(user: @user, hackatime_names: %w[thing])
    @devlog = create_devlog(@project)
    sign_in_as(@user)
  end

  test "the owner edits a devlog and the page shows when it was edited" do
    get project_path(@project)

    assert_select "a.devlog-edit[href=?]", edit_project_devlog_path(@project, @devlog)
    assert_select ".devlog-edited", count: 0

    get edit_project_devlog_path(@project, @devlog)

    assert_response :success
    assert_select "textarea[name='devlog[body]']", text: @devlog.body

    patch project_devlog_path(@project, @devlog), params: { devlog: { body: "Rewrote the ledger wiring after review, and fixed the streak count." } }

    assert_redirected_to project_path(@project, anchor: "devlog_#{@devlog.id}")
    assert @devlog.reload.edited?
    follow_redirect!

    assert_select ".devlog-edited", text: /Edited/
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/devlog_edited.html"), response.body)
  end

  test "editing the text keeps the attached media, and new files replace them" do
    @devlog.media.attach([ screenshot_upload(as: "one.png"), screenshot_upload(as: "two.png") ])

    patch project_devlog_path(@project, @devlog),
          params: { devlog: { body: "Rewrote the ledger wiring after review, and fixed the streak count.", media: [ "" ] } }

    assert_equal %w[one.png two.png], @devlog.reload.media.map { |item| item.filename.to_s }.sort

    patch project_devlog_path(@project, @devlog),
          params: { devlog: { body: @devlog.body, media: [ screenshot_upload(as: "three.png") ] } }

    assert_equal %w[three.png], @devlog.reload.media.map { |item| item.filename.to_s }
  end

  test "the owner deletes a devlog posted by mistake, and the next one covers its time" do
    get edit_project_devlog_path(@project, @devlog)
    assert_select "form[action=?] input[name=_method][value=delete]", project_devlog_path(@project, @devlog)

    delete project_devlog_path(@project, @devlog)

    assert_redirected_to project_path(@project)
    assert_not Devlog.exists?(@devlog.id)
    assert_equal @project.counted_seconds, Devlog.seconds_since_last(@project)
    follow_redirect!
    assert_select ".flash, [role=status]", text: /Devlog deleted/
    File.write(Rails.root.join("tmp/screenshots/devlog_deleted.html"), response.body)
  end

  test "a reviewed devlog or one under review can't be deleted" do
    @devlog.update_columns(status: Devlog.statuses[:approved])
    delete project_devlog_path(@project, @devlog)
    assert Devlog.exists?(@devlog.id)

    pending = create_devlog(create_project(user: @user, hackatime_names: %w[other]))
    pending.project.update_columns(status: Project.statuses[:submitted])
    delete project_devlog_path(pending.project, pending)
    assert Devlog.exists?(pending.id)

    sign_in_as(create_user)
    delete project_devlog_path(@project, @devlog)
    assert_response :not_found
  end

  test "saving without changes leaves the edit time alone" do
    patch project_devlog_path(@project, @devlog), params: { devlog: { body: @devlog.body } }

    assert_not @devlog.reload.edited?
  end

  test "saving a body stored with CRLF line breaks unchanged leaves the edit time alone" do
    Devlog.where(id: @devlog.id).update_all([ "body = ?", "Wired the ledger up to the coins page.\r\nFixed the streak count too." ])
    @devlog.reload
    patch project_devlog_path(@project, @devlog), params: { devlog: { body: @devlog.body } }

    assert_not @devlog.reload.edited?
  end

  test "a devlog is locked while its project is in review" do
    post ship_project_path(@project), params: { project: { used_tutorial: "false" } }
    assert @project.reload.submitted?

    get edit_project_devlog_path(@project, @devlog)
    assert_redirected_to project_path(@project)

    patch project_devlog_path(@project, @devlog), params: { devlog: { body: "Changed " * 20 } }

    assert_redirected_to project_path(@project)
    assert_not_equal "Changed " * 20, @devlog.reload.body
  end

  test "the edit preview shows the typed text with the current media, and saves nothing" do
    @devlog.media.attach(screenshot_upload(as: "one.png"))
    saved = @devlog.reload.attributes

    post project_devlog_preview_path(@project, @devlog),
         params: { devlog: { body: "Got the **inventory grid** saving.", link: "https://example.com/releases/1" } }

    assert_response :success
    File.write(Rails.root.join("tmp/screenshots/devlog_edit_preview.html"), response.body)
    assert_select "turbo-frame#devlog_edit_preview[target=_top] .devlog-card" do
      assert_select ".devlog-body strong", text: "inventory grid"
      assert_select "a[href='https://example.com/releases/1']"
      assert_select ".devlog-card__media img", count: 1
      assert_select ".devlog-card__deck", count: 0
    end
    assert_equal saved, @devlog.reload.attributes
  end

  test "the edit preview leaves out media that new files replace, and links that aren't http URLs" do
    @devlog.media.attach(screenshot_upload(as: "one.png"))

    post project_devlog_preview_path(@project, @devlog),
         params: { replaces_media: "1", devlog: { body: "Got the inventory grid saving.", link: "javascript:alert(1)" } }

    assert_response :success
    assert_select ".devlog-card__media", count: 0
    assert_not_includes response.body, "javascript:alert"
    assert_equal 1, @devlog.reload.media.count
  end

  test "the edit preview keeps current timelapses until the picker sends a choice" do
    DevlogTimelapse.create!(devlog: @devlog, lapse_id: "tl-one", name: "Encoder wiring", hackatime_project: "thing",
                            playback_url: "https://cdn.lapse.example/tl-one.mp4", duration: 754, recorded_at: 2.hours.ago)

    post project_devlog_preview_path(@project, @devlog), params: { devlog: { body: @devlog.body } }
    assert_select ".devlog-card__media video[src='https://cdn.lapse.example/tl-one.mp4']"

    post project_devlog_preview_path(@project, @devlog), params: { devlog: { body: @devlog.body, lapse_ids: [ "" ] } }
    assert_select ".devlog-card__media", count: 0
    assert_equal 1, @devlog.timelapses.count
  end

  test "another member's devlog can't be previewed" do
    sign_in_as(create_user)

    post project_devlog_preview_path(@project, @devlog), params: { devlog: { body: "Got the inventory grid saving." } }

    assert_response :not_found
  end

  test "someone else cannot edit it" do
    sign_in_as(create_user)

    get edit_project_devlog_path(@project, @devlog)

    assert_response :not_found
  end
end
