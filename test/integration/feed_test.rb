# frozen_string_literal: true

require "test_helper"

class FeedTest < ActionDispatch::IntegrationTest
  setup do
    @maker = create_user(username: "bramric")
    @viewer = create_user(username: "cornifer")
  end

  def devlog_at(project, at, body: "Wired the ledger up to the coins page, streaks count now too.")
    devlog = create_devlog(project, body: body)
    devlog.update_columns(created_at: at)
    devlog
  end

  def member = create_user(username: "m#{SecureRandom.hex(4)}")

  def card_ids = css_select(".feed-card").map { |card| card["id"] }

  def save_body(name)
    path = Rails.root.join("tmp/screenshots/#{name}.html")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, response.body)
  end

  test "latest shows one card per devlog, newest first, two per project at most" do
    busy = create_project(user: @maker, title: "Busy")
    quiet = create_project(user: member, title: "Quiet")
    busy_logs = 3.times.map { |i| devlog_at(busy, (i + 1).hours.ago) }
    quiet_log = devlog_at(quiet, 30.minutes.ago)

    sign_in_as @viewer
    get feed_path

    assert_equal [ quiet_log, busy_logs[0], busy_logs[1] ].map { |d| dom_id(d, :feed) }, card_ids
    assert_select ".feed-more", count: 0
    assert_select ".feed-end"
    save_body("feed-latest")
  end

  test "rejected devlogs, hidden owners and taken-down projects stay out" do
    shown = devlog_at(create_project(user: @maker), 1.hour.ago)
    rejected = devlog_at(create_project(user: member), 2.hours.ago)
    rejected.update_columns(status: Devlog.statuses[:rejected])
    gone_project = create_project(user: member)
    gone = devlog_at(gone_project, 3.hours.ago)
    gone_project.update!(deleted_at: Time.current)
    suspended = member
    banned = devlog_at(create_project(user: suspended), 4.hours.ago)
    suspended.update_column(:suspended_at, Time.current)
    hackatime_banned = member
    restricted = devlog_at(create_project(user: hackatime_banned), 5.hours.ago)
    hackatime_banned.update_column(:hackatime_trust_level, User::HACKATIME_BANNED_LEVEL)
    pardoned = member
    overridden = devlog_at(create_project(user: pardoned), 6.hours.ago)
    pardoned.update_columns(hackatime_trust_level: User::HACKATIME_BANNED_LEVEL, hackatime_ban_overridden_at: Time.current)
    DevlogComment.create!(devlog: shown, author: hackatime_banned, body: "hidden note from a banned account")

    sign_in_as @viewer
    get feed_path

    assert_equal [ dom_id(shown, :feed), dom_id(overridden, :feed) ], card_ids
    [ rejected, gone, banned, restricted ].each { |devlog| assert_select "##{dom_id(devlog, :feed)}", count: 0 }
    assert_no_match "hidden note from a banned account", response.body

    get projects_feed_path
    [ banned, restricted ].each { |devlog| assert_select "a[href=?]", project_path(devlog.project), count: 0 }
  end

  test "latest scrolls by cursor, and a devlog posted mid-scroll does not shift the next page" do
    logs = 22.times.map do |i|
      devlog_at(create_project(user: member, title: "Project #{i}"), (i + 1).minutes.ago)
    end

    sign_in_as @viewer
    get feed_path
    assert_equal logs.first(20).map { |d| dom_id(d, :feed) }, card_ids
    frame = css_select("turbo-frame.feed-more").sole
    assert_equal "lazy", frame["loading"]

    devlog_at(create_project(user: member, title: "Late"), Time.current)

    get frame["src"], headers: { "Turbo-Frame" => frame["id"] }
    assert_select "turbo-frame##{frame['id']}"
    assert_equal logs.last(2).map { |d| dom_id(d, :feed) }, card_ids
    assert_select "turbo-frame.feed-more turbo-frame", count: 0
    assert_select "nav[aria-label=Feed]", count: 0
  end

  test "for you holds followed projects and people, and liking a devlog adds nothing" do
    followed = create_project(user: @maker, title: "Followed")
    followed_logs = 3.times.map { |i| devlog_at(followed, (i + 1).hours.ago) }
    person = create_user(username: "hornet")
    by_person = devlog_at(create_project(user: person, title: "Needle"), 5.hours.ago)
    liked = devlog_at(create_project(user: member, title: "Liked"), 6.hours.ago)

    @viewer.follow!(followed)
    @viewer.follow!(person)
    @viewer.like!(liked)

    sign_in_as @viewer
    get for_you_feed_path

    assert_equal (followed_logs + [ by_person ]).map { |d| dom_id(d, :feed) }, card_ids
    assert_select "##{dom_id(by_person, :feed)} form[action=?]", follow_path(@viewer.follows.find_by(followable: person)),
                  text: /Following/
    assert_select "##{dom_id(followed_logs.first, :feed)} form[action=?]", follows_path do
      assert_select "input[name=followable_type][value=User]"
      assert_select "input[name=followable_id][value=?]", @maker.id.to_s
    end
    save_body("feed_follow_user")
  end

  test "popular ranks the week's engagement and slots a new builder's first devlog fourth" do
    veterans = 4.times.map do |i|
      project = create_project(user: member, title: "Veteran #{i}")
      devlog_at(project, 20.days.ago)
      project
    end
    hot, warm, mild, cold = veterans.map.with_index { |project, i| devlog_at(project, (i + 1).hours.ago) }
    3.times { member.like!(hot) }
    2.times { member.like!(warm) }
    member.like!(mild)
    DevlogComment.create!(devlog: mild, author: hot.user, body: "nice")
    newcomer = devlog_at(create_project(user: create_user(username: "tiso"), title: "First"), 3.days.ago)
    stale = devlog_at(veterans.first, 10.days.ago)
    member.like!(stale)

    sign_in_as @viewer
    get popular_feed_path

    assert_equal [ hot, mild, warm, newcomer ].map { |d| dom_id(d, :feed) }, card_ids
    assert_select "##{dom_id(cold, :feed)}", count: 0
    assert_select "##{dom_id(stale, :feed)}", count: 0
    save_body("feed-popular")
  end

  def bare_project(title)
    project = create_project(user: member, title: title)
    project.screenshot.purge
    project.reload
  end

  def timelapse_on(devlog, id, **attrs)
    DevlogTimelapse.create!({ devlog: devlog, lapse_id: id, name: id, hackatime_project: "thing",
                              playback_url: "https://cdn.lapse.example/#{id}.mp4",
                              thumbnail_url: "https://cdn.lapse.example/#{id}.jpg",
                              duration: 754, recorded_at: 1.day.ago }.merge(attrs))
  end

  def card_for(project) = "a.project-card[href='#{project_path(project)}']"

  test "projects take a cover from listed devlog images, then available timelapses, else show no art" do
    imaged = bare_project("Imaged")
    devlog_at(imaged, 3.hours.ago).tap { |d| d.media.attach(screenshot_upload(as: "older.png")) }
    devlog_at(imaged, 2.hours.ago).tap { |d| d.media.attach(screenshot_upload(as: "newest.png")) }
    devlog_at(imaged, 1.hour.ago).tap do |d|
      d.media.attach(screenshot_upload(as: "rejected.png"))
      d.update_columns(status: Devlog.statuses[:rejected])
    end

    lapsed = bare_project("Lapsed")
    timelapse_on(devlog_at(lapsed, 3.hours.ago), "kept")
    timelapse_on(devlog_at(lapsed, 2.hours.ago), "gone", unavailable_at: 1.hour.ago)
    timelapse_on(devlog_at(lapsed, 1.hour.ago), "hidden").devlog.update_columns(status: Devlog.statuses[:rejected])

    bare = bare_project("Bare")
    devlog_at(bare, 4.hours.ago)
    shot = create_project(user: member, title: "Shot")
    devlog_at(shot, 5.hours.ago).tap { |d| d.media.attach(screenshot_upload(as: "ignored.png")) }

    get projects_feed_path

    assert_select "#{card_for(imaged)} .plate__art[title='Cover from a devlog'] img" do |img|
      assert_match "newest", img.sole["src"]
    end
    assert_select "#{card_for(lapsed)} .plate__art[title='Cover from a devlog'] img[src=?]",
                  "https://cdn.lapse.example/kept.jpg"
    assert_select "#{card_for(bare)} .plate__art", count: 0
    assert_select "#{card_for(shot)} .plate__art:not([title]) img[alt='Screenshot of Shot']"
    %w[older rejected hidden gone ignored].each { |name| assert_no_match(/#{name}\.(webp|png|jpg)/, response.body) }
    save_body("feed/projects-covers")
  end

  test "loading covers costs the same number of queries for two projects as for six" do
    count_for = lambda do
      queries = 0
      counter = ->(*, payload) { queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached] }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { get projects_feed_path }
      assert_response :ok
      queries
    end
    add_pair = lambda do
      devlog_at(bare_project("Image"), 1.hour.ago).media.attach(screenshot_upload)
      timelapse_on(devlog_at(bare_project("Lapse"), 1.hour.ago), SecureRandom.hex(4))
    end

    add_pair.call
    two = count_for.call
    2.times { add_pair.call }

    assert_equal two, count_for.call
    assert_select ".plate__art[title='Cover from a devlog']", count: 6
  end

  test "the projects tab switches to rows that stay rows on later pages, in a cookie of its own" do
    25.times { |i| devlog_at(create_project(user: member, title: "Project #{i}"), (i + 1).minutes.ago) }
    long = bare_project("Icewind Suite (Dirge of Coppelia / Nemesis of Coppelius) and a much longer tail")
    devlog_at(long, 30.seconds.ago)

    get projects_feed_path
    assert_select ".feed-projects .project-card", count: FeedController::PROJECTS_PER
    assert_select ".view-switch a[aria-current=true][aria-label=Gallery]"

    get projects_feed_path(view: "list")
    assert_select ".project-row", count: FeedController::PROJECTS_PER
    assert_select ".project-card", count: 0
    assert_select ".view-switch a[aria-current=true][aria-label=List]"
    assert_select "a.project-row[href=?]", project_path(long) do
      assert_select ".project-row__initial", text: "I"
      assert_select ".project-row__meta", text: /#{Regexp.escape(long.user.display_name)} · 1m ago/
    end
    save_body("feed/projects-list")

    frame = css_select("turbo-frame.feed-more").sole
    get frame["src"], headers: { "Turbo-Frame" => frame["id"] }
    assert_select ".project-row", count: 2
    assert_select ".project-card", count: 0

    get projects_feed_path
    assert_select ".project-row", count: FeedController::PROJECTS_PER

    get feed_path(view: "gallery")
    get projects_feed_path
    assert_select ".project-row", count: FeedController::PROJECTS_PER
    assert_equal "list", cookies["feed_projects_view"]
    assert_equal "gallery", cookies["feed_view"]
    assert_nil cookies["list_view"]

    sign_in_as long.user
    get projects_path
    assert_select ".collection--gallery a[href=?]", project_path(long)
  end

  test "devlog tabs default to one column beside a side panel of listed work, and gallery drops the panel" do
    liked = devlog_at(create_project(user: @maker, title: "Liked ledger"), 2.days.ago)
    2.times { member.like!(liked) }
    DevlogComment.create!(devlog: liked, author: member, body: "nice")
    rejected = devlog_at(create_project(user: member, title: "Rejected rover"), 2.days.ago)
    member.like!(rejected)
    rejected.update_columns(status: Devlog.statuses[:rejected])
    fresh = create_project(user: member, title: "Fresh kiln")
    create_devlog(fresh)
    older = create_project(user: member, title: "Older moss")
    devlog_at(older, 3.days.ago)
    create_devlog(older)
    first_rejected = create_project(user: member, title: "Hidden synth")
    create_devlog(first_rejected).update_columns(status: Devlog.statuses[:rejected])
    20.times { |i| devlog_at(create_project(user: member, title: "Filler #{i}"), (i + 3).days.ago) }

    sign_in_as @viewer
    get feed_path
    assert_select ".feed-columns .feed-list--list:not([data-controller])"
    assert_select ".view-switch a[aria-current=true][aria-label=List]"
    assert_select ".feed-aside" do
      assert_select "ol li:first-child a[href=?]", devlog_link_path(liked), text: "Liked ledger"
      assert_select "ol li:first-child .feed-aside__meta", text: "#{@maker.display_name} · 2 reactions · 1 comment"
      assert_select "a", text: "Rejected rover", count: 0
      assert_select "ul a[href=?]", project_path(fresh), text: "Fresh kiln"
      assert_select "ul a", count: 1
    end
    save_body("feed/feed-list")

    frame = css_select("turbo-frame.feed-more").sole
    get frame["src"], headers: { "Turbo-Frame" => frame["id"] }
    assert_select ".feed-card"
    assert_select ".feed-aside", count: 0

    get popular_feed_path(view: "gallery")
    assert_select ".feed-list[data-controller=masonry]"
    assert_select ".feed-aside", count: 0
    get feed_path
    assert_select ".feed-list[data-controller=masonry]"
    assert_equal "gallery", cookies["feed_view"]
    assert_nil cookies["feed_projects_view"]
    get projects_feed_path
    assert_select ".feed-projects[data-controller=masonry]"
  end

  test "the side panel leaves out a section with no rows" do
    devlog_at(create_project(user: @maker, title: "Quiet"), 10.days.ago)

    get feed_path
    assert_select ".feed-card"
    assert_select ".feed-aside", count: 0

    create_devlog(create_project(user: @maker, title: "Fresh kiln"))
    get feed_path
    assert_select ".feed-aside h2", count: 1, text: "New today"
  end

  test "a member with no devlog sees a prompt to post one on the first page of Latest only" do
    devlog_at(create_project(user: @maker), 1.hour.ago)
    prompt = ".feed-prompt"

    get feed_path
    assert_select prompt, count: 0

    sign_in_as @viewer
    get feed_path
    assert_select prompt do
      assert_select "h2", text: "Post your first devlog"
      assert_select "a[href=?]", projects_path, text: "Projects"
    end
    get feed_path(after: "x")
    assert_select prompt, count: 0
    get popular_feed_path
    assert_select prompt, count: 0

    sign_in_as @maker
    get feed_path
    assert_select prompt, count: 0
  end
end
