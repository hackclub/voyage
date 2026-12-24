# frozen_string_literal: true

require "application_system_test_case"

# Ways it could fail: a boat is drawn over land, an islet or a control, so it can't be clicked; a message
# with markup runs as HTML; a like or report doesn't show; a stranger is offered Remove; an area with more
# boats than places never shows the rest; the Boats tab doesn't open from the prize booth link, after a
# refused launch or after a removal; the launch form doesn't fit beside Valencia; the launch form doesn't
# launch a boat or the member's own boat isn't marked.
class MessageBoatsSystemTest < ApplicationSystemTestCase
  COVERED = <<~JS
    [...document.querySelectorAll(".map-boat")].filter((boat) => {
      const box = boat.getBoundingClientRect()
      const top = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2)
      return top?.closest(".map-boat") !== boat
    }).map((boat) => {
      const box = boat.getBoundingClientRect()
      const top = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2)
      return `${boat.getAttribute("aria-label")} under ${top?.tagName}.${top?.className?.baseVal ?? top?.className}`
    })
  JS

  setup { [ :fairgrounds, :silver_shells ].each { Flipper.enable(it) } }
  teardown { [ :fairgrounds, :silver_shells ].each { Flipper.disable(it) } }

  setup do
    @member = create_user(username: "member")
    give_shells(@member, 100)
  end

  test "boats sit on open water, open their message, and take a like and a report" do
    WorldMap::BOAT_AREAS.each do |area, spec|
      spec[:places].each_index { |i| launch("#{area}#{i}", area, "ahoy from #{area} #{i}") }
    end
    boat = User.find_by!(username: "south0").message_boats.sole
    boat.update_columns(body: "<b>bold</b> <img src=x onerror=alert(1)> claim")
    sign_in_as(@member)

    [ [ 1440, 900 ], [ 1280, 720 ], [ MobileViewport::WIDTH, MobileViewport::HEIGHT ] ].each do |width, height|
      visit "/home"
      resize_viewport(width, height)
      assert_selector ".overview--explored"
      assert_selector ".map-boat", count: MessageBoat.count, visible: :all
      settle_the_screen
      assert_empty page.evaluate_script(COVERED), "boats covered at #{width}"
      screenshot "message-boats/map-#{width}"
    end

    resize_viewport(1440, 900)
    visit "/home"
    assert_selector ".map-boat", count: MessageBoat.count, visible: :all
    settle_the_screen
    click_boat("@south0")
    within "#message-boat-dialog" do
      assert_text "<b>bold</b> <img src=x onerror=alert(1)> claim"
      assert_no_selector "img"
      assert_link "@south0"
      assert_no_button "Remove"
      click_on "Like"
      assert_selector "[data-message-boats-target=likes]", text: "1"
      click_on "Report"
      assert_text "Reported to staff."
      screenshot "message-boats/dialog-1440"
    end
    assert_equal [ 1, 1 ], [ boat.reload.likes_count, boat.reports.count ]

    visit "/home"
    assert_selector ".map-boat", count: MessageBoat.count, visible: :all
    settle_the_screen
    click_boat("@south0")
    within "#message-boat-dialog" do
      assert_selector "[data-message-boats-target=like][aria-pressed=true]", text: "1"
      assert_text "Reported to staff."
      assert_no_button "Report"
    end
  end

  test "a reviewer removes a boat from its dialog and the removal is logged" do
    boat = launch("south0", "south", "ahoy")
    reviewer = sign_in_as(create_reviewer(username: "checker"))
    visit "/home"
    resize_viewport(1440, 900)
    assert_selector ".map-boat", count: 1, visible: :all
    settle_the_screen
    click_boat("@south0")
    within("#message-boat-dialog") { accept_confirm { click_on "Remove" } }

    assert_no_selector ".map-boat", visible: :all
    assert_equal reviewer, boat.reload.removed_by
    assert_equal [ "message_boat.removed", boat ], AdminAction.last.then { [ it.action, it.target ] }
    assert_equal 0, boat.user.reload.message_boats_owned
  end

  test "an area with more boats than places shows them in turn" do
    places = WorldMap::BOAT_AREAS["southeast"][:places].size
    (places + 2).times { |i| launch("east#{i}", "southeast", "boat #{i}") }
    sign_in_as(@member)

    with_const(MessageBoat, :ROTATE_EVERY, 2.seconds) do
      visit "/home"
      assert_selector ".map-boat", count: places
      seen = Set.new
      eventually(timeout: 12) do
        seen.merge(page.evaluate_script("[...document.querySelectorAll('.map-boat')].map((boat) => boat.getAttribute('aria-label'))"))
        seen.size == places + 2
      end
      assert_equal places + 2, seen.size, "every boat gets a turn"
    end
  end

  test "Valencia talks only after a click and answers a question" do
    sign_in_as(@member)
    visit "/map/arcade"
    resize_viewport(1440, 900)
    panel = ".map-panel[data-region=arcade]"
    assert_selector panel, text: "Fairgrounds"
    assert_no_selector "#{panel} .scene"
    screenshot "message-boats/valencia-quiet-1440"

    click_on "Talk to Valencia"
    assert_selector "#{panel} .scene__name", text: "Valencia"
    assert_selector "#{panel} .scene", text: "Hey @member, I'm Valencia!"
    6.times do
      break if page.has_selector?("#{panel} .choice", text: "What do you sell?", wait: 1)

      find("#{panel} .scene__box").click
    end
    screenshot "message-boats/valencia-choices-1440"
    [ [ 1024, 640 ], [ 1280, 720 ] ].each do |width, height|
      resize_viewport(width, height)
      screenshot "message-boats/valencia-choices-#{width}"
    end
    resize_viewport(1440, 900)
    find("#{panel} .choice", text: "What do you sell?").click
    3.times do
      break if page.has_selector?("#{panel} .scene", text: "stocking message boats", wait: 1)

      find("#{panel} .scene__box").click
    end
    assert_selector "#{panel} .scene", text: "I'm stocking message boats"
    screenshot "message-boats/valencia-reply-1440"

    find("#arcade-tab-booth").click
    assert_selector "#{panel} .booth__item"
    [ [ 1280, 720 ], [ 1920, 1080 ] ].each do |width, height|
      resize_viewport(width, height)
      screenshot "message-boats/valencia-booth-#{width}"
    end

    execute_script("document.cookie = 'theme=dark; path=/'")
    visit "/map/arcade"
    resize_viewport(1440, 900)
    click_on "Talk to Valencia"
    [ "Just here to play.", "What do you sell?" ].each do |wanted|
      8.times do
        break if page.has_selector?("#{panel} .choice", text: wanted, wait: 1)

        find("#{panel} .scene__box").click
      end
      find("#{panel} .choice", text: "Just here to play.").click if wanted == "Just here to play."
    end
    assert_selector "#{panel} .choice.is-said", text: "Just here to play."
    screenshot "message-boats/valencia-choices-dark-1440"
  end

  test "the prize booth sells boats for shells in a quantity dialog" do
    sign_in_as(@member)
    visit "/map/arcade"
    resize_viewport(1440, 900)
    within(".map-panel[data-region=arcade]") do
      click_on "Prize booth"
      assert_text "Owned: 0"
      click_on "Buy"
    end
    within("#boat-purchase") do
      fill_in "Quantity", with: 2
      assert_selector "[data-quantity-total-target=total]", text: "120"
      screenshot "message-boats/prize-booth-dialog-1440"
      click_on "Buy"
    end
    assert_text "You don't have enough silver shells. It costs 120."
    assert_selector "#arcade-panel-booth", text: "Owned: 0"

    within("#arcade-panel-booth") { click_on "Buy" }
    within("#boat-purchase") { click_on "Buy" }
    assert_text "You bought a message boat."
    assert_selector "#arcade-panel-booth", text: "Owned: 1"
    assert_selector ".map-panel[data-region=arcade] [data-shell-balance]", text: "40"
    assert_equal [ 40, 1 ], [ @member.shells, @member.reload.message_boats_owned ]
    screenshot "message-boats/prize-booth-1440"
    resize_viewport(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    screenshot "message-boats/prize-booth-390"
  end

  test "the Boats tab launches an owned boat and marks it on the map" do
    sign_in_as(@member)
    visit "/map/arcade"
    resize_viewport(1440, 900)
    tab = "#arcade-panel-boats"
    click_on "Boats"
    within(tab) { click_on "Prize booth" }
    assert_selector "#arcade-panel-booth", text: "Owned: 0"

    @member.increment!(:message_boats_owned)
    visit "/map/arcade"
    click_on "Boats"
    fill_in "Message", with: "you #{MessageBoat::BLOCKED_WORDS.first}"
    accept_confirm { click_on "Launch" }
    assert_text "Message has a word that isn't allowed."
    assert_field "Message", with: "you #{MessageBoat::BLOCKED_WORDS.first}"

    fill_in "Message", with: "first boat out"
    assert_text "14 / 280"
    assert_selector ".boat__area.is-picked[data-area=south]", visible: :all
    select "Southeast water", from: "Area"
    assert_selector ".boat__area.is-picked[data-area=southeast]", visible: :all, count: 1
    [ [ 1024, 640 ], [ 1440, 900 ] ].each do |width, height|
      resize_viewport(width, height)
      screenshot "message-boats/boats-tab-#{width}"
    end
    dismiss_confirm("Launch this boat? It can't be refunded.") { click_on "Launch" }
    assert_equal 1, @member.reload.message_boats_owned
    accept_confirm { click_on "Launch" }

    assert_current_path "/home"
    assert_selector ".map-boat--mine", count: 1
    assert_equal [ 0, 100 ], [ @member.reload.message_boats_owned, @member.shells ]
    screenshot "message-boats/launched-1440"

    visit "/map/arcade"
    click_on "Boats"
    assert_selector tab, text: "days remaining"
    resize_viewport(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    screenshot "message-boats/boats-tab-390"
    accept_confirm { within(tab) { click_on "Remove" } }
    assert_selector tab, text: "You can launch another boat in 1 day."
    assert_no_selector ".map-boat", visible: :all
    assert_equal 0, @member.reload.message_boats_owned
  end

  private

  def give_shells(user, amount)
    ShellEntry.create!(user: user, kind: :arcade_reward, amount: amount, week: Quests::Weekly.week_of(Time.current))
  end

  def launch(username, area, body)
    user = create_user(username: username)
    user.increment!(:message_boats_owned)
    MessageBoat.launch!(user: user, body: body, area: area)
  end

  # Selenium can't scroll an SVG group into view, so the click goes to the boat's centre.
  def click_boat(author)
    x, y = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector(".map-boat[aria-label='Message boat from #{author}']").getBoundingClientRect()
        return [Math.round(box.x + box.width / 2), Math.round(box.y + box.height / 2)]
      })()
    JS
    page.driver.browser.action.move_to_location(x, y).click.perform
  end

  def resize_viewport(width, height)
    chrome = page.evaluate_script("[window.outerWidth - window.innerWidth, window.outerHeight - window.innerHeight]")
    page.current_window.resize_to(width + chrome[0], height + chrome[1])
  end

  def with_const(owner, name, value)
    original = owner.const_get(name)
    owner.send(:remove_const, name)
    owner.const_set(name, value)
    yield
  ensure
    owner.send(:remove_const, name)
    owner.const_set(name, original)
  end
end
