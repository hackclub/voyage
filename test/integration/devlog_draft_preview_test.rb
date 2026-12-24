# frozen_string_literal: true

require "test_helper"

class DevlogDraftPreviewTest < ActionDispatch::IntegrationTest
  MINE_URL = "https://api.lapse.hackclub.com/api/timelapse/myPublishedTimelapses"

  setup do
    @user = create_user(hackatime_user_id: "4821", lapse_access_token: "lp_token",
                        lapse_token_expires_at: 1.day.from_now)
    @project = create_project(user: @user, hackatime_names: %w[thing])
    @project.hackatime_links.first.update!(counted_seconds: 3.hours.to_i)
    sign_in_as(@user)
  end

  def draft(**attrs)
    @project.create_devlog_draft!({ body: "Got the **inventory grid** saving between runs." }.merge(attrs))
  end

  def save_artifact(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/#{name}.html"), response.body)
  end

  test "the preview shows the draft as a devlog card without likes or comments, and saves nothing" do
    draft(link: "https://example.com/releases/1").media.attach(screenshot_upload)

    assert_no_difference [ "Devlog.count", "ProjectEvent.count" ] do
      get project_devlog_draft_preview_path(@project)
    end

    assert_response :success
    save_artifact "devlog_draft_preview"
    assert_select "turbo-frame#devlog_draft_preview .devlog-card" do
      assert_select ".devlog-body strong", text: "inventory grid"
      assert_select ".devlog-card__hours", text: "3h"
      assert_select ".devlog-card__media img[src*='/representations/']", count: 1
      assert_select "a[href='https://example.com/releases/1']"
      assert_select ".devlog-card__deck", count: 0
    end
    assert @project.reload_devlog_draft.media.attached?
  end

  test "a draft link that isn't an http URL is not rendered as a link" do
    draft(link: "javascript:alert(1)")

    get project_devlog_draft_preview_path(@project)

    assert_response :success
    assert_select "a[href^='javascript']", count: 0
    assert_not_includes response.body, "javascript:alert"
  end

  test "a mention of another member links to their profile" do
    other = create_user(username: "maplebrook")
    draft(body: "Paired with @#{other.username} to get the inventory grid saving between runs.")

    get project_devlog_draft_preview_path(@project)

    assert_select "turbo-frame#devlog_draft_preview[target=_top]"
    assert_select ".devlog-body a[href='#{profile_path(other.username)}']", text: "@#{other.username}"
  end

  test "markdown that members commonly mistype still renders, and nothing they wrote is dropped" do
    other = create_user(username: "maplebrook")
    draft(body: <<~MARKDOWN)
      #1 on the list was the **save bug **that wiped runs, and ~~old ~~code is gone. ~Slack style~ works.

      Drew it on a <canvas> with Vec<String>, about ~5 to ~6 hours, in ~/code and ~/art, and **a** b **c**.

      Run `pay @maplebrook **now **ok` or ask @maplebrook.

      ```
      **kept **as @maplebrook typed ~it~
      ```

      <script>alert(1)</script> <img src=x onerror=alert(1)>

      ## Real heading
    MARKDOWN

    get project_devlog_draft_preview_path(@project)

    assert_response :success
    save_artifact "devlog_preview_markdown_cases"
    assert_select ".devlog-body" do |(body)|
      assert_select "h1", count: 0
      assert_select "h2", text: "Real heading"
      assert_equal [ "save bug", "a", "c" ], body.css("strong").map(&:text)
      assert_equal [ "old", "Slack style" ], body.css("del").map(&:text)
      assert_includes body.text, "#1 on the list was the save bug that wiped runs, and old code is gone."
      assert_includes body.text, "Drew it on a <canvas> with Vec<String>, about ~5 to ~6 hours, in ~/code and ~/art"
      assert_equal "pay @maplebrook **now **ok", body.at_css("p code").text
      assert_equal "**kept **as @maplebrook typed ~it~\n", body.at_css("pre code").text
      assert_select "a[href='#{profile_path(other.username)}']", text: "@maplebrook", count: 1
      assert_select "script, img, canvas, [onerror]", count: 0
    end
  end

  test "tables, dividers, numbered lists and checkboxes render the way they were typed" do
    draft(body: <<~MARKDOWN.gsub("\n", "\r\n"))
      Benchmarks:
      | run | `ms` |
      |---|---|
      | cold | 40 |

      First half
      ---
      - last bullet
      ---

      3. third https://example.com/a
         1. nested
      4. fourth

      - [ ] sorting
      - [x] **saving**
      - [link](https://example.com/b)

      ```
      text
      ---
      3. kept
      | a | b |
      |---|---|
      ```
    MARKDOWN

    get project_devlog_draft_preview_path(@project)

    assert_response :success
    save_artifact "devlog_preview_blocks"
    assert_select ".devlog-body" do |(body)|
      assert_equal [ "Benchmarks:", "First half" ], body.css("> p").map(&:text)
      assert_equal %w[run ms cold 40], body.css("table th, table td").map(&:text)
      assert_select "hr", count: 2
      assert_select "h1, h2", count: 0
      assert_equal [ "3", nil ], body.css("ol").map { |list| list["start"] }
      assert_select "ol[start='3'] > li", count: 2
      assert_select "a[href='https://example.com/a']", text: "https://example.com/a"
      assert_equal [ false, true ], body.css("li > input[type=checkbox][disabled]").map { |box| box.key?("checked") }
      assert_equal [ "sorting", "saving" ], body.css("li:has(> input)").map { |item| item.text.strip }
      assert_equal "text\n---\n3. kept\n| a | b |\n|---|---|\n", body.at_css("pre code").text
      assert_no_match(/[\u{E000}\u{E001}]/, body.to_html)
    end
  end

  test "list numbers stay with their own list, inside quotes and next to line breaks" do
    draft(body: "1. a | b\n   5. nested\n\ntext\n\n3. first  \n   second\n\n> 7. quoted")

    get project_devlog_draft_preview_path(@project)

    assert_response :success
    save_artifact "devlog_preview_list_numbers"
    assert_select ".devlog-body" do |(body)|
      assert_equal [ nil, "5", "3", "7" ], body.css("ol").map { |list| list["start"] }
      assert_select "ol[start='3'] > li > br", count: 1
      assert_select "blockquote ol[start='7'] > li", text: "quoted"
    end
  end

  test "an empty draft says there is nothing to preview" do
    get project_devlog_draft_preview_path(@project)

    assert_response :success
    assert_select "turbo-frame#devlog_draft_preview", text: /Nothing to preview yet\./
    assert_select ".devlog-card", count: 0
  end

  def stub_one_timelapse
    stub_request(:get, MINE_URL).with(query: hash_including({}))
      .to_return(status: 200, headers: { "Content-Type" => "application/json" },
                 body: { ok: true, data: { timelapses: [ {
                   id: "tl-ok", name: "Encoder wiring", createdAt: 2.hours.ago.to_f * 1000, visibility: "PUBLIC",
                   duration: 754, playbackUrl: "https://cdn.lapse.example/tl-ok.mp4",
                   thumbnailUrl: "https://cdn.lapse.example/tl-ok.jpg", private: { hackatimeProject: "thing" }
                 } ], nextCursor: nil } }.to_json)
  end

  test "chosen timelapses show in the preview" do
    draft(lapse_ids: %w[tl-ok])
    stub_one_timelapse

    get project_devlog_draft_preview_path(@project)

    assert_select ".devlog-card__media video[src='https://cdn.lapse.example/tl-ok.mp4']"
    assert_select "p.text-red-700", count: 0
    assert_equal 0, DevlogTimelapse.count
  end

  test "a chosen timelapse that can no longer be attached is called out" do
    draft(lapse_ids: %w[tl-ok tl-gone])
    stub_one_timelapse

    get project_devlog_draft_preview_path(@project)

    assert_select ".devlog-card__media video", count: 1
    assert_select "p", text: "One of those timelapses can't go on this devlog. Reload the page and choose again."
  end

  test "a member whose Lapse connection lapsed is told to reconnect" do
    draft(lapse_ids: %w[tl-ok])
    @user.update!(lapse_access_token: nil)

    get project_devlog_draft_preview_path(@project)

    assert_response :success
    assert_select "p", text: "Connect Lapse again to attach timelapses."
  end

  test "the rest of the preview still renders when Lapse can't be reached" do
    draft(lapse_ids: %w[tl-ok])
    stub_request(:get, MINE_URL).with(query: hash_including({})).to_return(status: 503)

    get project_devlog_draft_preview_path(@project)

    assert_response :success
    assert_select ".devlog-body strong", text: "inventory grid"
    assert_select "p", text: "Couldn't reach Lapse. Your timelapses aren't shown here."
  end

  test "another member's draft can't be previewed" do
    draft
    sign_in_as(create_user)

    get project_devlog_draft_preview_path(@project)

    assert_response :not_found
  end
end
