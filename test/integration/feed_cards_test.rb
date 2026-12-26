# frozen_string_literal: true

require "test_helper"

class FeedCardsTest < ActionDispatch::IntegrationTest
  setup do
    @maker = create_user(username: "bramric")
    @viewer = create_user(username: "cornifer")
    @project = create_project(user: @maker, title: "Coin Ledger")
  end

  def timelapse(devlog, id, **attrs)
    DevlogTimelapse.create!({ devlog: devlog, lapse_id: id, name: "Encoder wiring", hackatime_project: "thing",
                              playback_url: "https://cdn.lapse.example/#{id}.mp4",
                              thumbnail_url: "https://cdn.lapse.example/#{id}.jpg",
                              duration: 754, recorded_at: Time.zone.local(2026, 12, 3, 10) }.merge(attrs))
  end

  def save_body(name)
    path = Rails.root.join("tmp/screenshots/feed/#{name}.html")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, response.body)
  end

  test "a card leads with the project title, then the maker, short time and hours" do
    devlog = create_devlog(@project)
    devlog.update_columns(created_at: 2.hours.ago, covered_seconds: 3 * 3600)

    sign_in_as @viewer
    get feed_path

    assert_select "##{dom_id(devlog, :feed)} .feed-card__head" do
      assert_select ".feed-card__title[href=?]", project_path(@project), text: "Coin Ledger"
      assert_select ".feed-card__meta", text: /\A\s*@bramric\s*·\s*2h ago\s*·\s*3h of work\s*\z/
      assert_select "time[title]"
    end
    assert_no_match ">on<", response.body
  end

  test "under a tenth of an hour the hours are left out" do
    devlog = create_devlog(@project)
    devlog.update_columns(covered_seconds: 150)

    sign_in_as @viewer
    get feed_path

    assert_select "##{dom_id(devlog, :feed)} .feed-card__meta" do |meta|
      assert_no_match(/of work/, meta.text)
    end
  end

  test "zero counts read Like and Comment, and counts from one read 1 reaction and 6 comments" do
    quiet = create_devlog(@project)
    busy = create_devlog(create_project(user: create_user(username: "tiso"), title: "Busy"))
    @maker.like!(busy)
    6.times { |i| DevlogComment.create!(devlog: busy, author: @maker, body: "note #{i}") }

    sign_in_as @viewer
    get feed_path
    save_body("feed-cards-counts")

    assert_select "##{dom_id(quiet, :feed)} .devlog-card__deck" do
      assert_select "button", text: "Like"
      assert_select "summary", text: "Comment"
    end
    assert_select "##{dom_id(busy, :feed)} .devlog-card__deck" do
      assert_select ".reactions__summary", text: /\A1\s*reaction\z/
      assert_select "summary", text: "6 comments"
    end
  end

  test "the owner sees the same labels on their own card" do
    create_devlog(@project)

    sign_in_as @maker
    get feed_path

    assert_select ".devlog-card__deck .chip", text: "Like"
  end

  test "a clipped body ends in a See more link to the devlog" do
    devlog = create_devlog(@project, body: "Wired the ledger up. " * 30)

    sign_in_as @viewer
    get feed_path

    assert_select "##{dom_id(devlog, :feed)} a.devlog-card__more[href=?]", devlog_link_path(devlog),
                  text: "See more"
  end

  test "more than four media items split into scrolling pages of four" do
    five = create_devlog(@project, media: Array.new(5) { |i| screenshot_upload(as: "shot-#{i}.png") })
    timelapse(five, "tl-paged")
    four = create_devlog(create_project(user: create_user(username: "quirrel"), title: "Four"),
                         media: Array.new(4) { |i| screenshot_upload(as: "shot-#{i}.png") })

    sign_in_as @viewer
    get feed_path
    save_body("feed-cards-media-pages")

    assert_select "##{dom_id(five, :feed)} .devlog-media-pages[tabindex='0'][aria-label='Attachments']", count: 1
    assert_select "##{dom_id(five, :feed)} .devlog-media-dot", count: 2
    assert_select "##{dom_id(five, :feed)} .devlog-media-dot[aria-current=true][aria-label='Page 1 of 2']", count: 1
    assert_select "##{dom_id(five, :feed)} .devlog-media-pages > .devlog-media.devlog-media--grid", count: 2 do |pages|
      assert_select pages.first, "> img", count: 4
      assert_select pages.last, "> img", count: 1
      assert_select pages.last, ".lapse-card__media", count: 1
    end
    assert_select "##{dom_id(four, :feed)} .devlog-media-pages", count: 0
    assert_select "##{dom_id(four, :feed)} .devlog-card__media [tabindex], ##{dom_id(four, :feed)} .devlog-media-dots", count: 0
    assert_select "##{dom_id(four, :feed)} .devlog-media--grid > img", count: 4

    get project_path(@project)
    assert_select ".devlog-media-pages > .devlog-media--grid", count: 2
  end

  test "timelapses sit in the media grid beside images, and removed ones say so" do
    mixed = create_devlog(@project, media: [ screenshot_upload ])
    timelapse(mixed, "tl-mixed")
    alone = create_devlog(create_project(user: create_user(username: "tiso"), title: "Alone"))
    timelapse(alone, "tl-alone")
    gone = create_devlog(create_project(user: create_user(username: "hornet"), title: "Gone"))
    timelapse(gone, "tl-gone", unavailable_at: 1.day.ago)

    sign_in_as @viewer
    get feed_path
    save_body("feed-cards-timelapses")

    assert_select ".lapse-strip", count: 0
    assert_select "##{dom_id(mixed, :feed)} .devlog-media.devlog-media--grid" do
      assert_select "> img", count: 1
      assert_select "video[preload=none][src=?][poster=?]",
                    "https://cdn.lapse.example/tl-mixed.mp4", "https://cdn.lapse.example/tl-mixed.jpg"
      assert_select ".lapse-pill", text: "3 Dec 2026"
      assert_select "a[href=?]", "https://lapse.hackclub.com/timelapse/tl-mixed", text: "Encoder wiring"
    end
    assert_select "##{dom_id(alone, :feed)} .devlog-media:not(.devlog-media--grid) video[preload=none]", count: 1
    assert_select "##{dom_id(gone, :feed)} .devlog-media" do
      assert_select "video", count: 0
      assert_select ".lapse-card__gone", text: "No longer on Lapse"
    end
  end
end
