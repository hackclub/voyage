# frozen_string_literal: true

require "test_helper"

class ReviewQueueArrangementTest < ActionDispatch::IntegrationTest
  setup do
    @small = queued("Small software", hours: 1, shipped: 3.days.ago)
    @big = queued("Big hardware", hours: 9, shipped: 1.day.ago, project_type: :hardware, platforms: [])
    @middle = queued("Middle reship", hours: 4, shipped: 2.days.ago)
    @middle.events.create!(actor: @middle.user, kind: :reshipped, visibility: :shared)
    sign_in_as create_reviewer
    get review_root_path(view: "list")
  end

  test "the queue keeps oldest-first order with no options" do
    get review_root_path

    assert_equal [ @small, @middle, @big ].map(&:title), queue_titles
  end

  test "sorting by hours and by latest ship reorders the queue" do
    get review_root_path(sort: "most_hours")
    assert_equal [ @big, @middle, @small ].map(&:title), queue_titles

    get review_root_path(sort: "fewest_hours")
    assert_equal [ @small, @middle, @big ].map(&:title), queue_titles

    get review_root_path(sort: "newest")
    assert_equal [ @big, @middle, @small ].map(&:title), queue_titles
    assert_select "p", text: "Ordered by how long they have been waiting.", count: 0
  end

  test "the ship filter splits reships from first ships, and reships carry a badge" do
    get review_root_path(ship: "reship")
    assert_equal [ @middle.title ], queue_titles
    assert_select "tbody td", text: /reship/

    get review_root_path(ship: "first")
    assert_equal [ @small, @big ].map(&:title), queue_titles
  end

  test "the platform filter matches any of several platforms and stays on links and hidden fields" do
    @small.update_columns(platforms: %w[web])
    @middle.update_columns(platforms: %w[linux windows])
    queued("Phone app", hours: 2, shipped: 1.hour.ago, platforms: %w[android])

    get review_root_path(platform: %w[web linux])
    assert_equal [ @small, @middle ].map(&:title), queue_titles
    assert_select "summary.field", text: "Web, Linux"
    assert_select "input[name='platform[]'][checked]", count: 2
    assert_select "form#bulk-tag input[type=hidden][name=platform][value='web,linux']"
    assert_select "a.stat-filter[href*='platform=web%2Clinux']"
    assert_select "a", text: "Clear"

    get review_root_path(platform: "web,linux")
    assert_equal [ @small, @middle ].map(&:title), queue_titles

    get review_root_path(platform: "web")
    assert_equal [ @small.title ], queue_titles

    [ "", "amiga", [ "" ], { a: "web" } ].each do |ignored|
      get review_root_path(platform: ignored)
      assert_equal 4, queue_titles.size, ignored.inspect
      assert_select "a", text: "Clear", count: 0
    end
  end

  test "grouping by type puts a heading over each run, sorted within it" do
    get review_root_path(group: "type", sort: "most_hours")

    assert_equal [ @middle, @small, @big ].map(&:title), queue_titles
    assert_equal %w[Software Hardware], css_select("tr.table__group th").map { |th| th.text.strip }

    File.write(Rails.root.join("tmp/review_queue_grouped.html"), response.body)
  end

  test "search matches a title or the participant, and an empty result says so" do
    get review_root_path(q: "middle")
    assert_equal [ @middle.title ], queue_titles

    get review_root_path(q: "nothing like this")
    assert_select "body", text: /Nothing waiting matches these filters/
  end

  private

  def queued(title, hours:, shipped:, **attrs)
    project = create_shipped_project(title: title, **attrs)
    project.hackatime_links.create!(hackatime_project_name: title.parameterize, counted_seconds: hours * 3600)
    project.update_column(:shipped_at, shipped)
    project
  end

  def queue_titles
    css_select("[data-list=waiting] tbody td.table__primary a.link").map { |link| link.text.strip }
  end
end
