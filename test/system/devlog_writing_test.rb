# frozen_string_literal: true

require "application_system_test_case"

class DevlogWritingSystemTest < ApplicationSystemTestCase
  setup do
    @maker = create_user(name: "Cornifer", email: "cornifer@example.com", slack_id: "U0MAPMAKER")
    @project = create_project(user: @maker, hackatime_names: %w[thing])
    @project.hackatime_links.first.update!(counted_seconds: 8.hours.to_i)
    sign_in_as(@maker)
  end

  def box = find("#devlog_body")

  test "the payout line and tracked hours pick up time Hackatime has but the page had not cached" do
    coder = connected_user
    project = create_project(user: coder, hackatime_names: %w[engine])
    project.hackatime_links.first.update!(counted_seconds: 0)
    stub_hackatime_projects([ { name: "engine", total_seconds: 14 * 60 } ])
    stub_hackatime_hours(14 * 60)
    stub_hackatime_ai_seconds(0)
    sign_in_as(coder)

    visit project_path(project)
    assert_selector ".devlog-payout", text: "Covers 14m"
    assert_selector "#project-tracked-hours", text: "#{project.reload.counted_hours}h"
    page.execute_script("document.querySelector('.devlog-payout').scrollIntoView({ block: 'center' })")
    screenshot "devlog_payout_refreshed"
  end

  test "a failed Hackatime refresh leaves the cached payout line in place" do
    coder = connected_user
    project = create_project(user: coder, hackatime_names: %w[engine])
    stub_hackatime_projects([ "not a project" ])
    stub_hackatime_hours(60)
    sign_in_as(coder)

    visit project_path(project)
    assert_selector "turbo-frame#devlog_payout[complete] .devlog-payout", text: "Covers"
    assert_no_text "Content missing"
  end

  test "a devlog posted by mistake is deleted from its edit page" do
    devlog = create_devlog(@project)
    visit edit_project_devlog_path(@project, devlog)
    screenshot "devlog_edit_with_delete"

    accept_confirm { click_on "Delete devlog" }
    assert_text "Devlog deleted."
    assert_not Devlog.exists?(devlog.id)
  end

  test "an edit is previewed with its media before it is saved" do
    devlog = create_devlog(@project)
    devlog.media.attach(screenshot_upload(as: "one.png"))
    written = devlog.body
    visit edit_project_devlog_path(@project, devlog)
    box.fill_in with: "Got the **inventory grid** saving between runs, drag and drop included."
    screenshot "devlog_edit_with_preview_button"

    click_on "Preview"
    within "dialog#devlog_edit_preview_dialog" do
      assert_selector ".devlog-body strong", text: "inventory grid"
      assert_selector ".devlog-card__media img:not([src^='blob:'])", count: 1
      screenshot "devlog_edit_preview"
      click_on "Close"
    end

    attach_file "devlog_media", [ file_fixture("screenshot.png").to_s ] * 2, make_visible: true
    box.send_keys " Sorting comes next."
    click_on "Preview"
    within "dialog#devlog_edit_preview_dialog" do
      assert_selector ".devlog-body", text: "Sorting comes next."
      assert_selector ".devlog-card__media img[src^='blob:']", count: 2
      assert_no_selector ".devlog-card__media img:not([src^='blob:'])"
      assert page.evaluate_async_script(<<~JS), "a chosen file didn't display"
        const done = arguments[0]
        const images = [...document.querySelectorAll("#devlog_edit_preview_dialog .devlog-card__media img")]
        Promise.all(images.map((image) => image.decode())).then(() => done(true), () => done(false))
      JS
      screenshot "devlog_edit_preview_new_files"
      click_on "Close"
    end
    assert_equal written, devlog.reload.body
    assert_equal 1, devlog.media.count

    page.current_window.resize_to(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    scroll_to find_button("Save devlog"), align: :center
    assert page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth")
    screenshot "devlog_edit_with_preview_button_mobile"

    click_on "Save devlog"
    assert_text "was updated"
    assert_equal 2, devlog.reload.media.count
  end

  test "a draft follows the member to another device until it is posted" do
    create_devlog(@project)
    draft = "Halfway through the inventory screen, the drag and drop still snaps back."
    visit project_path(@project)
    page.execute_script("window.scrollTo(0, document.body.scrollHeight)")
    screenshot "devlog_payout_preview"

    box.fill_in with: draft
    assert eventually { @project.reload_devlog_draft&.body == draft }, "the draft was never saved"

    Capybara.using_session(:other_device) do
      sign_in_as(@maker)
      visit project_path(@project)
      assert_equal draft, box.value
      screenshot "devlog_draft_on_other_device"
    end

    visit project_path(@project)
    assert_equal draft, box.value
    click_on "Post devlog"

    assert_text "Devlog posted"
    assert_equal "", box.value
    assert_nil @project.reload_devlog_draft
  end

  test "media added to a draft is still there after a reload and goes on the posted devlog" do
    create_devlog(@project)
    visit project_path(@project)
    attach_file "devlog_media", file_fixture("screenshot.png").to_s, make_visible: true
    assert_selector "#devlog_draft_media .composer__file-item", count: 1
    assert eventually { @project.reload_devlog_draft&.media&.count == 1 }, "the draft media was never saved"

    visit project_path(@project)
    assert_selector "#devlog_draft_media img", count: 1
    assert_selector "[data-devlog-composer-target=files] .composer__file-item", count: 0
    page.execute_script("document.getElementById('devlog_draft_media').scrollIntoView({ block: 'center' })")
    screenshot "devlog_draft_media_after_reload"

    box.fill_in with: "Wired up the inventory grid so dragged items finally stay in their slots."
    click_on "Post devlog"

    assert_text "Devlog posted"
    devlog = @project.devlogs.find_by!(body: "Wired up the inventory grid so dragged items finally stay in their slots.")
    assert_equal [ "screenshot.png" ], devlog.media.map { |item| item.filename.to_s }
    assert ActiveStorage::Blob.exists?(devlog.media.first.blob_id)
    assert_nil @project.reload_devlog_draft
  end

  test "a file can be removed from a draft before posting" do
    visit project_path(@project)
    attach_file "devlog_media", file_fixture("screenshot.png").to_s, make_visible: true
    assert_selector "#devlog_draft_media .composer__file-item", count: 1

    click_on "Remove screenshot.png"
    assert_no_selector "#devlog_draft_media .composer__file-item"
    assert eventually { @project.reload_devlog_draft.nil? }, "the empty draft was kept"
  end

  test "a draft is previewed as the public devlog card before it is posted" do
    visit project_path(@project)
    box.fill_in with: "Got the **inventory grid** saving between runs, drag and drop included."
    attach_file "devlog_media", file_fixture("screenshot.png").to_s, make_visible: true
    assert_selector "#devlog_draft_media .composer__file-item", count: 1

    click_on "Preview"

    within "dialog#devlog_draft_preview_dialog" do
      assert_selector ".devlog-card .devlog-body strong", text: "inventory grid"
      assert_selector ".devlog-card__media img", count: 1
      assert_no_selector ".devlog-card__deck"
      screenshot "devlog_draft_preview"
      click_on "Close"
    end

    box.send_keys " Sorting comes next."
    click_on "Preview"
    assert_selector "dialog#devlog_draft_preview_dialog .devlog-body", text: "Sorting comes next."
    assert_equal 0, @project.devlogs.count
  end

  test "the preview says so when a file didn't upload" do
    visit project_path(@project)
    box.fill_in with: "Got the inventory grid saving between runs, drag and drop included."
    attach_file "devlog_media", file_fixture("not_an_image.txt").to_s, make_visible: true
    assert_selector "#devlog_draft_media [role=alert]"

    click_on "Preview"

    within "dialog#devlog_draft_preview_dialog" do
      assert_selector ".devlog-card .devlog-body", text: "inventory grid"
      assert_no_selector ".devlog-card__media"
      assert_text "Some files didn't upload, so they aren't shown here."
      screenshot "devlog_draft_preview_failed_upload"
    end
  end

  test "posting during an upload shows that it is uploading and posts once it finishes" do
    visit project_path(@project)
    hold_uploads
    box.fill_in with: "Got the inventory grid saving between runs, drag and drop included."
    attach_file "devlog_media", file_fixture("screenshot.png").to_s, make_visible: true
    click_on "Post devlog"

    assert_button "Uploading…", disabled: true
    page.execute_script("document.getElementById('devlog_body').form.requestSubmit()")
    scroll_to find(".devlog-post"), align: :center
    screenshot "devlog_post_uploading"

    page.execute_script("window.releaseUpload()")
    assert_text "Wrote a devlog"
    assert_button "Post devlog"
    assert_equal [ 1 ], @project.devlogs.map { |devlog| devlog.media.count }
  end

  test "an upload cut off by the proxy is reported and posting again sends the file" do
    visit project_path(@project)
    hold_uploads
    box.fill_in with: "Got the inventory grid saving between runs, drag and drop included."
    attach_file "devlog_media", file_fixture("screenshot.png").to_s, make_visible: true
    click_on "Post devlog"
    assert_button "Uploading…", disabled: true

    page.execute_script("window.failUpload()")
    assert_selector "[data-autosave-target=uploadNotice]", text: "The upload failed."
    assert_button "Post devlog", disabled: false
    assert_equal 0, @project.devlogs.count
    scroll_to find(".devlog-post"), align: :center
    screenshot "devlog_post_upload_failed"

    click_on "Post devlog"
    assert_text "Wrote a devlog"
    assert_equal [ 1 ], @project.devlogs.map { |devlog| devlog.media.count }
  end

  test "removing the file that failed to upload clears the error" do
    visit project_path(@project)
    hold_uploads
    attach_file "devlog_media", file_fixture("screenshot.png").to_s, make_visible: true
    page.execute_script("window.failUpload()")
    assert_selector "[data-autosave-target=uploadNotice]"

    click_on "Remove screenshot.png"
    assert_no_selector "[data-autosave-target=uploadNotice]"
  end

  test "a file removed while it uploads is not posted" do
    visit project_path(@project)
    hold_uploads
    box.fill_in with: "Got the inventory grid saving between runs, drag and drop included."
    choose_media "first.png", "second.png", "third.png"
    click_on "Remove second.png"
    click_on "Post devlog"
    assert_button "Uploading…", disabled: true

    page.execute_script("window.releaseUpload()")
    assert_text "Wrote a devlog"
    assert_equal [ %w[first.png third.png] ], posted_media
    screenshot "devlog_posted_without_removed_file"
  end

  test "files added while another uploads are each posted once" do
    visit project_path(@project)
    hold_uploads
    box.fill_in with: "Got the inventory grid saving between runs, drag and drop included."
    choose_media "first.png"
    choose_media "first.png", "second.png"
    click_on "Post devlog"
    assert_button "Uploading…", disabled: true

    page.execute_script("window.releaseUpload()")
    assert_selector "#devlog_draft_media .composer__file-item", text: "first.png", count: 1
    page.execute_script("window.releaseUpload()")
    assert_text "Wrote a devlog"
    assert_equal [ %w[first.png second.png] ], posted_media
  end

  def posted_media = @project.devlogs.map { |devlog| devlog.media.map { |item| item.filename.to_s }.sort }

  def choose_media(*names)
    page.execute_script(<<~JS, names, Base64.strict_encode64(file_fixture("screenshot.png").binread))
      const bytes = Uint8Array.from(atob(arguments[1]), (char) => char.charCodeAt(0))
      const transfer = new DataTransfer()
      arguments[0].forEach((name) => transfer.items.add(new File([bytes], name, { type: "image/png", lastModified: 1 })))
      const input = document.getElementById("devlog_media")
      input.files = transfer.files
      input.dispatchEvent(new Event("change", { bubbles: true }))
    JS
  end

  def hold_uploads
    page.execute_script(<<~JS)
      const realFetch = window.fetch
      window.fetch = (url, options) => {
        if (!String(url).endsWith("/devlog_draft/attachments")) return realFetch(url, options)

        return new Promise((resolve) => {
          window.releaseUpload = () => resolve(realFetch(url, options))
          window.failUpload = () => resolve(new Response("", { status: 502 }))
        })
      }
    JS
  end

  test "several images on one devlog are laid out in a grid" do
    devlog = create_devlog(@project)
    devlog.media.attach(Array.new(3) { |i| screenshot_upload(as: "shot-#{i}.png") })
    visit project_path(@project)

    assert_selector ".devlog-media--grid img", count: 3
    page.execute_script("document.querySelector('.devlog-media--grid').scrollIntoView({ block: 'center' })")
    screenshot "devlog_media_grid"
  end

  test "the bar writes markdown around what is selected" do
    visit project_path(@project)

    box.fill_in with: "shipped the ledger"
    page.execute_script("const f = document.getElementById('devlog_body'); " \
                        "f.setSelectionRange(f.value.length - 6, f.value.length)")
    click_on "Bold"

    assert_equal "shipped the **ledger**", box.value
  end

  test "formatting a selection that ends in a space still renders in the preview" do
    visit project_path(@project)

    box.fill_in with: "Please suggest things to add next, not the old ledger page at all."
    select_in_box "suggest things "
    click_on "Bold"
    assert_equal "Please **suggest things** to add next, not the old ledger page at all.", box.value

    select_in_box "**suggest things** "
    click_on "Bold"
    assert_equal "Please suggest things to add next, not the old ledger page at all.", box.value

    select_in_box "suggest things "
    click_on "Bold"
    select_in_box " old ledger "
    click_on "Strikethrough"
    click_on "Preview"

    within "dialog#devlog_draft_preview_dialog" do
      assert_selector ".devlog-body strong", text: "suggest things"
      struck = find(".devlog-body del", text: "old ledger")
      assert_equal "line-through", struck.style("text-decoration-line")["text-decoration-line"]
      assert_operator preview_bottom_gap, :>=, 24
      screenshot "devlog_preview_formatting"
    end

    page.current_window.resize_to(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    assert_operator preview_bottom_gap, :>=, 24
    screenshot "devlog_preview_formatting_mobile"
  end

  test "formatting several lines at once marks each line and keeps list markers" do
    written = "Shipped the ledger page today.\n\n- faster saves\n- **new icons**\n- [ ] docs\n\n1. next up: sorting"
    formatted = "**Shipped the ledger page today.**\n\n- **faster saves**\n- **new icons**\n- [ ] **docs**\n\n1. **next up: sorting**"
    visit project_path(@project)

    box.fill_in with: written
    select_in_box written
    click_on "Bold"
    assert_equal formatted, box.value

    click_on "Preview"
    within "dialog#devlog_draft_preview_dialog" do
      assert_selector ".devlog-body strong", count: 5
      assert_selector ".devlog-body ul li strong", text: "faster saves"
      assert_selector ".devlog-body ol li strong", text: "next up: sorting"
      assert_no_text "**"
      screenshot "devlog_preview_several_lines"
      click_on "Close"
    end

    select_in_box formatted
    click_on "Bold"
    assert_equal written.delete("*"), box.value
  end

  test "tables, dividers, numbered lists and checkboxes fit in the preview on desktop and phones" do
    cells = %w[operation baseline_ms optimised_ms allocations retained_objects]
    visit project_path(@project)
    box.fill_in with: <<~MARKDOWN
      Benchmarks from today:
      | #{cells.join(" | ")} |
      |#{"---|" * cells.size}
      | save | 40 | 12 | 900 | 10 |
      | load | 35 | 11 | 700 | 8 |

      Next up
      ---
      98. sorting
      99. filters
         4. by name

      100. search

      - [ ] write docs
      - [x] fix saving, which took far longer than it should have because the ledger kept losing rows
      - plain bullet
    MARKDOWN
    click_on "Preview"

    within "dialog#devlog_draft_preview_dialog" do
      assert_selector ".devlog-body table td", text: "save"
      assert_selector ".devlog-body hr"
      assert_selector ".devlog-body ol[start='98'] > li", count: 3
      assert_selector ".devlog-body input[type=checkbox]:disabled", count: 2
      screenshot "devlog_preview_blocks"
      page.execute_script("document.documentElement.dataset.theme = 'dark'")
      screenshot "devlog_preview_blocks_dark"
      page.execute_script("delete document.documentElement.dataset.theme")
    end

    page.current_window.resize_to(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    assert page.evaluate_script(<<~JS), "the preview scrolls sideways"
      (() => {
        const panel = document.querySelector("#devlog_draft_preview_dialog .gate__panel")
        return panel.scrollWidth <= panel.clientWidth
      })()
    JS
    page.execute_script("document.querySelector('#devlog_draft_preview_dialog hr').scrollIntoView({ block: 'center' })")
    screenshot "devlog_preview_blocks_mobile"
  end

  def select_in_box(text)
    page.execute_script(<<~JS, text)
      const field = document.getElementById("devlog_body")
      const from = field.value.indexOf(arguments[0])
      field.setSelectionRange(from, from + arguments[0].length)
    JS
  end

  def preview_bottom_gap
    page.evaluate_script(<<~JS)
      (() => {
        const panel = document.querySelector("#devlog_draft_preview_dialog .gate__panel")
        const card = panel.querySelector(".devlog-card")
        return panel.getBoundingClientRect().bottom - card.getBoundingClientRect().bottom
      })()
    JS
  end

  test "the composer previews chosen media, counts characters and opens the link field" do
    page.driver.browser.manage.window.resize_to(2100, 1100)
    visit project_path(@project)

    box.fill_in with: "short note"
    assert_selector ".composer__count", text: "30 more characters"
    attach_file "devlog_media", [ file_fixture("screenshot.png").to_s ] * 2, make_visible: true
    assert_selector ".composer__file-item", count: 2
    first(".composer__file-remove").click
    assert_selector ".composer__file-item", count: 1

    assert_no_field "Release link"
    click_button "Release link"
    assert_field "Release link", focused: true
    box.fill_in with: "Got the login page working on the deployed site, not only locally."
    assert_no_selector ".composer__count", text: /more/
    scroll_to find(".project-devlogs"), align: :top
    screenshot "devlog_composer_wide"
  ensure
    page.driver.browser.manage.window.resize_to(1400, 1100)
  end

  test "typing after a heading keeps the heading" do
    visit project_path(@project)

    box.fill_in with: "What I built"
    click_on "Heading"
    box.send_keys(" today")

    assert_equal "## What I built today", box.value
  end
end
