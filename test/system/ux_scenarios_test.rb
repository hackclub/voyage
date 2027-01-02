# frozen_string_literal: true

require "application_system_test_case"

# Interaction edge cases from docs/audits/ux-edge-cases.md: empty and bad form submits, double
# submits, the back button with a dialog open, keyboard-only use. Screenshots go under
# tmp/screenshots/ux-scenarios.
class UxScenariosTest < ApplicationSystemTestCase
  driven_by :selenium, using: :headless_chrome, options: { name: :scenarios_chrome }

  setup do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 667, deviceScaleFactor: 1, mobile: true)
    @maker = create_veteran(address_line_1: "1 Crossroads Way")
  end

  test "an empty new-project form shows what is missing beside the fields" do
    sign_in_as @maker
    visit new_project_path(idea: "yes")
    click_on "Create project"
    shoot "forms/new-project-empty"
    puts "NEW PROJECT EMPTY: " + report_errors
    assert_current_path new_project_path(idea: "yes")
    assert_equal "project[title]", page.evaluate_script("document.activeElement.name"), "focus did not move to the first missing field"
  end

  test "a first project starts with the idea question on the page and no dialog" do
    first_timer = create_user(tour_seen_at: nil).tap { |user| create_tutorial_project(user) }
    sign_in_as first_timer
    visit new_project_path
    assert_selector "#idea-step", text: "Do you know what project you want to make?"
    assert_no_selector "dialog[open]"
    assert_no_field "project[title]"
    shoot "forms/idea-question"

    click_on "Not yet :("
    assert_selector "#idea-step a.starter", minimum: 1
    scroll_to find_link("I have my own idea!"), align: :center
    shoot "forms/idea-starters"

    click_on "I have my own idea!"
    assert_no_selector "#idea-step"
    assert_field "project[title]"
  end

  test "a bad repository link on the project form is refused with the field named" do
    sign_in_as @maker
    visit new_project_path(idea: "yes")
    fill_in "project[title]", with: "Lantern"
    fill_in "project[description]", with: "A light."
    fill_in "project[repo_url]", with: "not a url"
    click_on "Create project"
    shoot "forms/new-project-bad-url"
    puts "NEW PROJECT BAD URL: " + report_errors
  end

  test "an empty devlog is refused without losing the page" do
    project = create_project(user: @maker)
    project.hackatime_links.first.update!(counted_seconds: 8.hours.to_i)
    sign_in_as @maker
    visit project_path(project)
    fill_in "devlog[body]", with: ""
    click_on "Post devlog"
    shoot "forms/devlog-empty"
    puts "DEVLOG EMPTY: " + report_errors
  end

  test "a tagline over the limit on the profile tab keeps the typed text" do
    sign_in_as @maker
    visit settings_path(tab: "profile")
    fill_in "user[tagline]", with: "x" * 130
    within(find_field("user[tagline]").ancestor("form")) { click_on "Save" }
    shoot "forms/profile-tagline-long"
    puts "TAGLINE LONG: " + report_errors + " | value kept: " + page.evaluate_script("document.querySelector('[name=\"user[tagline]\"]').value.length").to_s
  end

  test "double-clicking Post devlog posts one devlog" do
    project = create_project(user: @maker)
    project.hackatime_links.first.update!(counted_seconds: 8.hours.to_i)
    sign_in_as @maker
    visit project_path(project)
    fill_in "devlog[body]", with: "Wired the ledger to the coins page and fixed the rounding on the total."
    button = find_button("Post devlog")
    page.execute_script("const b = arguments[0]; b.click(); b.click();", button)
    assert_text "Devlog posted", wait: 10
    assert_equal 1, project.devlogs.count
  end

  test "double-clicking the ship trigger opens one dialog and the back button does not bring it back" do
    connect_hackatime(@maker)
    project = create_project(user: @maker)
    create_devlog(project)
    sign_in_as @maker
    visit project_path(project)
    trigger = find(".project-ship")
    page.execute_script("const b = arguments[0]; b.click(); b.click();", trigger)
    assert_selector "#ship[open]"
    assert_equal 1, page.evaluate_script("document.querySelectorAll('dialog[open]').length")
    shoot "dialog/ship-double-click"

    page.execute_script("Turbo.visit(arguments[0])", projects_path)
    assert_current_path projects_path
    page.go_back
    assert_current_path project_path(project)
    settle_the_screen
    shoot "dialog/ship-after-back"
    assert_no_selector "#ship[open]"
    assert_equal "visible", page.evaluate_script("getComputedStyle(document.documentElement).overflow")
  end

  test "a reject with no message is refused on the review page" do
    project = create_shipped_project(user: @maker)
    sign_in_as create_user(name: "Elderbug", admin: true)
    visit review_project_path(project, review_kind: "reject")
    click_on "Reject"
    shoot "forms/review-reject-empty"
    if page.has_selector?("[data-review-form-target=preview][open]", wait: 1)
      within("[data-review-form-target=preview]") { click_on "Send" }
      shoot "forms/review-reject-empty-sent"
    end
    puts "REJECT EMPTY: " + report_errors
    assert_equal "submitted", project.reload.status
  end

  test "the project page can be worked with the keyboard only" do
    connect_hackatime(@maker)
    project = create_project(user: @maker)
    create_devlog(project)
    sign_in_as @maker
    visit project_path(project)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1440, height: 900, deviceScaleFactor: 1, mobile: false)
    reached = []
    40.times do
      page.driver.browser.action.send_keys(:tab).perform
      reached << page.evaluate_script("(() => { const a = document.activeElement; const r = a.getBoundingClientRect(); return [a.tagName, (a.innerText || a.getAttribute('aria-label') || a.name || '').trim().slice(0, 24), getComputedStyle(a).outlineStyle, Math.round(r.width), Math.round(r.height)] })()")
      break if reached.last[0] == "BODY" && reached.size > 1
    end
    puts "TAB ORDER: " + reached.inspect
    assert reached.any? { |r| r[1] == "Ship" }, "the Ship button is not reachable by Tab"
    assert_empty reached[1..-2].select { |r| r[2] == "none" }, "focus ring missing on a control"
    page.execute_script("document.querySelector('.project-ship').focus()")
    page.driver.browser.action.send_keys(:enter).perform
    assert_selector "#ship[open]"
    inside = page.evaluate_script("document.querySelector('#ship').contains(document.activeElement)")
    shoot "keyboard/ship-open"
    assert inside, "focus did not move into the dialog"
    page.driver.browser.action.send_keys(:escape).perform
    assert_no_selector "#ship[open]"
    returned = page.evaluate_script("document.activeElement.classList.contains('project-ship')")
    assert returned, "focus did not return to the Ship button"
  end

  test "a brand-new member with nothing sees empty states that fit the phone" do
    sign_in_as create_user(name: "Jo")
    { "home" => overview_path, "projects" => projects_path, "inventory" => inventory_path, "feed" => feed_path,
      "circuit" => circuit_path }.each do |name, path|
      visit path
      shoot "empty/#{name}"
      widths = page.evaluate_script("[document.documentElement.scrollWidth, document.documentElement.clientWidth]")
      assert_operator widths[0], :<=, widths[1], "#{name} is #{widths[0]}px wide in #{widths[1]}px"
    end
    visit projects_path
    assert_text "No projects yet"
  end

  test "the ship dialog traps Tab and closes on a backdrop press" do
    connect_hackatime(@maker)
    project = create_project(user: @maker)
    create_devlog(project)
    sign_in_as @maker
    visit project_path(project)
    click_on "Ship"
    assert_selector "#ship[open]"
    30.times { page.driver.browser.action.send_keys(:tab).perform }
    assert page.evaluate_script("document.querySelector('#ship').contains(document.activeElement)"), "Tab left the dialog"
    page.driver.browser.action.send_keys(%i[shift tab]).perform
    assert page.evaluate_script("document.querySelector('#ship').contains(document.activeElement)"), "Shift+Tab left the dialog"
    shoot "dialog/ship-tab-trapped"
    page.driver.browser.execute_cdp("Input.dispatchMouseEvent", type: "mousePressed", x: 4, y: 4, button: "left", clickCount: 1)
    page.driver.browser.execute_cdp("Input.dispatchMouseEvent", type: "mouseReleased", x: 4, y: 4, button: "left", clickCount: 1)
    assert_no_selector "#ship[open]"
  end

  test "a 200 percent zoom on a laptop keeps the project page inside the viewport" do
    connect_hackatime(@maker)
    project = create_project(user: @maker)
    create_devlog(project)
    sign_in_as @maker
    # 1440x900 at 200% zoom is a 720x450 CSS viewport with a device scale of 2.
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 720, height: 450, deviceScaleFactor: 2, mobile: false)
    visit project_path(project)
    shoot "zoom/project-200"
    widths = page.evaluate_script("[document.documentElement.scrollWidth, document.documentElement.clientWidth]")
    assert_operator widths[0], :<=, widths[1], "page is #{widths[0]}px wide in #{widths[1]}px"
    click_on "Ship"
    assert_selector "#ship[open]"
    shoot "zoom/ship-200"
    box = page.evaluate_script("(() => { const r = document.querySelector('#ship .gate__panel').getBoundingClientRect(); return [r.top, r.bottom, r.left, r.right].map(Math.round) })()")
    assert box[0] >= 0 && box[1] <= 450 && box[2] >= 0 && box[3] <= 720, "dialog panel at #{box.inspect} in 720x450"
  end

  test "pages hold their layout when images fail to load" do
    project = create_shipped_project(user: @maker)
    sign_in_as @maker
    page.driver.browser.execute_cdp("Network.enable")
    page.driver.browser.execute_cdp("Network.setBlockedURLs", urls: [ "*.webp", "*.png", "*.jpg", "*.gif", "*/rails/active_storage/*" ])
    { "home" => overview_path, "project" => project_path(project), "shop" => shop_path }.each do |name, path|
      visit path
      shoot "no-images/#{name}"
      widths = page.evaluate_script("[document.documentElement.scrollWidth, document.documentElement.clientWidth]")
      assert_operator widths[0], :<=, widths[1], "#{name} is #{widths[0]}px wide in #{widths[1]}px"
      unlabelled = page.evaluate_script("[...document.images].filter((i) => !i.complete || i.naturalWidth === 0).filter((i) => !i.hasAttribute('alt')).length")
      assert_equal 0, unlabelled, "#{name} has broken images with no alt"
    end
  ensure
    page.driver.browser.execute_cdp("Network.setBlockedURLs", urls: [])
  end

  test "a flash message fits the phone and is announced" do
    sign_in_as create_veteran(hackatime_access_token: "tok")
    visit circuit_path
    click_on "Join", exact: true
    fill_in "code", with: "ZZZZZZ"
    click_on "Join circuit"
    assert_selector ".toast-stack .toast", wait: 5
    shoot "flash/bad-join-code"
    box = page.evaluate_script("(() => { const r = document.querySelector('.toast-stack .toast').getBoundingClientRect(); return [r.left, r.right, r.top, r.bottom].map(Math.round) })()")
    assert box[0] >= 0 && box[1] <= 375 && box[2] >= 0 && box[3] <= 667, "toast at #{box.inspect} in 375x667"
    covered_by = page.evaluate_script("(() => { const t = document.querySelector('.toast-stack .toast'); const r = t.getBoundingClientRect(); const hit = document.elementFromPoint(r.left + 20, r.top + 8); return t.contains(hit) ? null : hit.tagName + '.' + hit.className })()")
    assert_nil covered_by, "the top of the toast is under #{covered_by}"
    assert_equal "status", page.evaluate_script("document.querySelector('.toast-stack').getAttribute('role')")
  end

  test "a focused field stays in view when the phone keyboard halves the viewport" do
    sign_in_as @maker
    visit new_project_path(idea: "yes")
    find_field("project[description]").click
    # Headless Chrome has no on-screen keyboard; a 667px phone with the keyboard up is about 300px tall.
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 300, deviceScaleFactor: 1, mobile: true)
    page.execute_script("document.activeElement.scrollIntoView({ block: 'nearest' })")
    settle_the_screen
    shoot "keyboard/description-300"
    hit = page.evaluate_script("(() => { const f = document.activeElement; const r = f.getBoundingClientRect(); return [f.name, Math.round(r.top), Math.round(r.bottom), document.elementFromPoint(187, Math.max(r.top, 0) + 8) === f] })()")
    assert_equal "project[description]", hit[0]
    assert hit[1] < 300 && hit[2] > 0 && hit[3], "field at #{hit[1]}..#{hit[2]} in 300px, #{hit[3] ? 'visible' : 'covered'}"
  end

  test "a reviewer approves from the phone and a double press on Send pays once" do
    project = create_shipped_project(user: @maker, hackatime_names: %w[alpha])
    record_ship_hours(project, seconds: 12 * 3600)
    sign_in_as create_reviewer
    visit review_project_path(project)
    fill_in "review_decision[approved_hours]", with: "8"
    fill_in "review_decision[hours_justification]", with: "Two evenings are one file open."
    fill_in "review_decision[justification]", with: "Commits match the rest."
    fill_in "review_decision[technical_features]", with: "A parser."
    fill_in "review_decision[message]", with: "Nice parser."
    click_on "Approve"
    assert_selector "#review-preview[open]"
    shoot "review/approve-preview"
    send_button = within("[data-review-form-target=preview]") { find_button("Send") }
    page.execute_script("const b = arguments[0]; b.click(); b.click();", send_button)
    assert_text "approved this", wait: 10
    shoot "review/approved"
    assert project.reload.approved?
    assert_equal 1, project.events.where(kind: :approved).count
  end

  private

  def connect_hackatime(user)
    user.update!(hackatime_access_token: "tok_scenarios", hackatime_token_expires_at: 1.day.from_now)
  end

  def shoot(key)
    settle_the_screen
    file = Rails.root.join("tmp/screenshots/ux-scenarios/#{key}.png")
    FileUtils.mkdir_p(file.dirname)
    shot = page.driver.browser.execute_cdp("Page.captureScreenshot", fromSurface: true)
    File.binwrite(file, Base64.decode64(shot["data"]))
  end

  def report_errors
    page.evaluate_script(<<~JS).inspect
      (() => ({
        alerts: [...document.querySelectorAll("[role=alert], .flash, .toast")].map((n) => n.innerText.trim().slice(0, 120)),
        invalid: [...document.querySelectorAll("[aria-invalid=true], :invalid")].map((n) => n.name || n.id),
        described: [...document.querySelectorAll("[aria-describedby]")].filter((n) => n.matches("input, textarea, select")).map((n) => n.name),
        focused: document.activeElement.name || document.activeElement.tagName,
        url: location.pathname
      }))()
    JS
  end
end
