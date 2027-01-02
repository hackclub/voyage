# frozen_string_literal: true

require "test_helper"

class ReviewQueueGalleryTest < ActionDispatch::IntegrationTest
  setup do
    @me = create_reviewer(name: "Hornet")
    @other = create_reviewer(name: "Quirrel")
  end

  test "the queue opens as a gallery, oldest first, with claimed submissions last and mine in their own section" do
    oldest = queued("Oldest", shipped: 3.days.ago)
    claimed = queued("Claimed by someone else", shipped: 4.days.ago)
    newer = queued("Newer", shipped: 2.hours.ago)
    tagged = queued("Tagged for me", shipped: 1.hour.ago)
    mine = queued("Claimed by me", shipped: 30.minutes.ago)
    claimed.claim!(@other)
    mine.claim!(@me)
    tagged.retag!(actor: @other, reviewers: [ @me ])

    sign_in_as @me
    travel_to Time.current do
      get review_root_path
    end

    assert_select ".collection--gallery"
    assert_select "table", count: 0
    assert_equal [ tagged, mine ].map(&:title), card_titles("[data-section=mine]")
    assert_equal [ oldest, newer, claimed ].map(&:title), card_titles("[data-section=queue]")
    assert_select "[data-section=queue] .review-card", text: /waiting 2 hours/
    assert_select "[data-section=queue] .review-card img"
    assert_select ".stat-filter", text: /Tagged for you/, count: 0
    assert_select ".stat-filter", text: /5\s*Waiting/
    save_artifact("review_queue_gallery")
  end

  test "the Yours section shows only on the first page and carries the reship badge" do
    tagged = queued("Tagged reship", shipped: 1.hour.ago)
    tagged.events.create!(actor: tagged.user, kind: :reshipped, visibility: :shared)
    tagged.retag!(actor: @other, reviewers: [ @me ])

    sign_in_as @me
    get review_root_path
    assert_select "[data-section=mine] .review-card", text: /Reship/

    get review_root_path(page: 2)
    assert_select "[data-section=mine]", count: 0
  end

  test "the filters sit in a row instead of a popover" do
    sign_in_as @me
    get review_root_path

    assert_select "details summary", text: /Filters/, count: 0
    %w[type ship sort group].each { |name| assert_select "form select[name=#{name}]" }
    assert_select "form input[type=checkbox][name='platform[]']", count: Project::PLATFORMS.size
  end

  test "the old tagged list link opens the queue" do
    tagged = queued("Tagged for me", shipped: 1.hour.ago)
    tagged.retag!(actor: @other, reviewers: [ @me ])

    sign_in_as @me
    get review_root_path(list: "tagged")

    assert_equal [ tagged.title ], card_titles("[data-section=mine]")
  end

  test "the list view still works and keeps the same order" do
    oldest = queued("Oldest", shipped: 3.days.ago)
    claimed = queued("Claimed", shipped: 4.days.ago)
    claimed.claim!(@other)

    sign_in_as @me
    get review_root_path(view: "list")

    titles = css_select("[data-list=waiting] tbody td.table__primary a.link").map { it.text.strip }
    assert_equal [ oldest, claimed ].map(&:title), titles
  end

  private

  def queued(title, shipped:)
    project = create_shipped_project(title: title)
    project.update_column(:shipped_at, shipped)
    project
  end

  def card_titles(section)
    css_select("#{section} .review-card h3").map { it.text.strip }
  end

  def save_artifact(name)
    File.write(Rails.root.join("tmp/screenshots/#{name}.html").tap { it.dirname.mkpath }, response.body)
  end
end
