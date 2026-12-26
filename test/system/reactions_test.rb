# frozen_string_literal: true

require "application_system_test_case"

# Ways this can fail: the row doesn't open on hover or closes on the way to it; it is cut off by the card or the
# screen edge; a click on the main button opens the row instead of liking; a keyboard user can't reach the row, or
# loses their place after picking; the update replaces the thread and closes the comments.
class ReactionsTest < ApplicationSystemTestCase
  setup do
    @owner = create_user(username: "bramric")
    @project = create_shipped_project(user: @owner)
    @devlog = create_devlog(@project)
    @commenter = create_user(username: "quirrel")
    @comment = DevlogComment.create!(devlog: @devlog, author: @commenter, body: "Love the ledger.")
    %w[myla iselda].each { |name| Like.react!(create_user(username: name), @devlog, "yay") }
    Like.react!(@owner, @comment, "heavysob")
    @fan = create_user(username: "cornifer")
  end

  test "hovering opens the row, a pick shows on the button, and a click removes it" do
    sign_in_as(@fan)
    visit project_path(@project)

    within("##{dom_id(@devlog, :like)}") do
      assert_selector ".reactions__total", text: "2"
      assert_no_selector ".reactions__picker"
      find(".reactions__main").hover
      assert_selector ".reactions__picker"
      find("button[aria-label='Upvote']").hover
      assert_selector ".reactions__name", text: "Upvote"
      assert_picker_on_screen
    end
    screenshot "reactions-picker"
    page.execute_script("document.documentElement.dataset.theme = 'dark'")
    screenshot "reactions-picker-dark"

    within("##{dom_id(@devlog, :like)}") do
      find("button[aria-label='Upvote']").click
      assert_selector ".reactions__main[aria-pressed=true]", text: "Upvote"
      assert_selector ".reactions__total", text: "3"
    end
    screenshot "reactions-picked"

    within("##{dom_id(@devlog, :like)}") do
      find(".reactions__main").click
      assert_selector ".reactions__main[aria-pressed=false]", text: "Like"
      find(".reactions__main").click
      assert_selector ".reactions__main[aria-pressed=true]", text: "Like"
    end
    assert_equal "like", Like.find_by!(liker: @fan, likeable: @devlog).kind
  end

  test "the arrow button opens the row for the keyboard, and focus stays on the comment" do
    sign_in_as(@fan)
    visit project_path(@project)
    open_comments

    within("##{dom_id(@comment, :like)}") do
      find(".reactions__more").send_keys(:enter)
      assert_selector ".reactions__picker button[aria-label='Like']:focus"
      page.driver.browser.switch_to.active_element.send_keys(:escape)
      assert_no_selector ".reactions__picker"
      assert_selector ".reactions__more:focus"

      find(".reactions__more").send_keys(:enter)
      page.driver.browser.switch_to.active_element.send_keys(:arrow_right)
      assert_selector "button[aria-label='Yay']:focus"
      page.driver.browser.switch_to.active_element.send_keys(:enter)
      assert_selector ".reactions__main[aria-pressed=true]:focus", text: "Yay"
      assert_selector ".reactions__total", text: "2"
    end
    screenshot "reactions-comment"
  end

  test "the row fits a phone, on a devlog and on a comment" do
    Like.react!(@fan, @devlog, "tw_sparkling_heart")
    sign_in_as(@fan)
    in_phone_frame(feed_path) do
      deck = find(".devlog-card__deck", match: :first)
      assert deck.has_selector?(".reactions__main[aria-pressed=true]")
      settle_the_screen
      screenshot "reactions-390-feed"
      assert_equal 390, page.evaluate_script("window.innerWidth")
      assert page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth"),
             "the feed scrolls sideways"
      cut_off = page.evaluate_script(<<~JS, deck)
        (() => {
          const row = arguments[0].getBoundingClientRect()
          const parts = [...arguments[0].querySelectorAll(".key, .truncate, .reactions__summary")].filter((part) => part.checkVisibility())
          return parts.filter((part) => part.getBoundingClientRect().right > row.right + 1 ||
            (part.matches(".truncate") && part.scrollWidth > part.clientWidth + 1)).map((part) => part.className)
        })()
      JS
      assert_empty cut_off, "part of the row is cut off"
    end

    in_phone_frame(project_path(@project)) do
      open_comments
      [ @devlog, @comment ].each do |record|
        within("##{dom_id(record, :like)}") do
          find(".reactions__more").click
          assert_selector ".reactions__picker"
          assert_picker_on_screen
        end
        screenshot "reactions-390-#{record.class.name.underscore}"
        within("##{dom_id(record, :like)}") { find(".reactions__more").click }
      end
    end
  end

  test "the author opens who reacted, with a tab per reaction" do
    Like.react!(@fan, @devlog, "like")
    sign_in_as(@owner)
    visit project_path(@project, view: "public")
    find("button[aria-label='3 reactions']").click

    within("dialog#likers_dialog_devlog_#{@devlog.id}") do
      assert_link "@cornifer"
      click_on "Yay"
      assert_no_link "@cornifer"
      assert_link "@myla"
    end
    screenshot "reactions-dialog"
  end

  private

  # Firefox won't make its window narrower than 500px.
  def in_phone_frame(path, &)
    visit root_path
    page.execute_script(<<~JS, path)
      document.body.innerHTML = '<iframe id="phone" style="width:390px;height:844px;border:0"></iframe>'
      document.getElementById("phone").src = arguments[0]
    JS
    within_frame("phone", &)
  end

  def open_comments
    return if page.has_selector?("##{dom_id(@comment, :like)}", wait: 1)

    within("##{dom_id(@devlog)}") { find(".devlog-card__thread > summary").click }
  end

  def assert_picker_on_screen
    settle_the_screen
    fits = page.evaluate_script(<<~JS)
      (() => {
        const box = [...document.querySelectorAll(".reactions__picker")].find((p) => p.matches(":popover-open")).getBoundingClientRect()
        return box.left >= 0 && box.top >= 0 && box.right <= document.documentElement.clientWidth
      })()
    JS
    assert fits, "the reaction row goes off the screen"
  end
end
