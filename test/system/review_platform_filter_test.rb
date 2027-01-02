# frozen_string_literal: true

require "application_system_test_case"

class ReviewPlatformFilterTest < ApplicationSystemTestCase
  setup do
    { "Greenpath Radio" => "web", "Crystal Lamp" => "linux", "Dream Nail" => "android" }.each do |title, platform|
      create_shipped_project(title: title).update_columns(platforms: [ platform ])
    end
    sign_in_as create_reviewer(name: "Hornet")
  end

  %w[light dark].each do |theme|
    test "ticking two platforms filters the queue once the menu closes, in the #{theme} theme" do
      execute_script("document.cookie = 'theme=#{theme}; path=/'")
      visit review_root_path

      find("summary", text: "Any platform").click
      check "Web (playable in a browser)"
      check "Linux"
      assert_text "Dream Nail"
      screenshot "review-queue/platform-menu-#{theme}"

      find("h1", text: "Review").click
      assert_no_text "Dream Nail"
      assert_text "Greenpath Radio"
      assert_text "Crystal Lamp"
      assert_selector "summary", text: "Web, Linux"
      screenshot "review-queue/platform-filtered-#{theme}"
    end
  end

  test "Escape closes the menu, and closing it unchanged keeps the page" do
    visit review_root_path
    execute_script("window.samePage = true; document.addEventListener('turbo:visit', () => { window.samePage = false })")

    find("summary", text: "Any platform").click
    check "Web (playable in a browser)"
    uncheck "Web (playable in a browser)"
    find_field("Linux").send_keys(:escape)
    assert_no_field "Linux"
    assert_equal "Any platform", evaluate_script("document.activeElement.textContent")
    assert evaluate_script("window.samePage")
  end

  test "the menu stays on a phone-width screen" do
    page.current_window.resize_to(500, 844)
    visit review_root_path
    find("summary", text: "Any platform").click
    assert_field "Linux"
    assert_equal 0, evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    screenshot "review-queue/platform-menu-mobile"
  end
end
