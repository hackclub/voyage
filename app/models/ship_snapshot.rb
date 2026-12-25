# frozen_string_literal: true

# One ship of a project: its verdict, the title, description, links and screenshot as they were
# shipped, and the Hackatime time for the exact window between the ship before it and this one,
# so neither a review nor a listing depends on what the project says later.
class ShipSnapshot < ApplicationRecord
  include AttachedMedia
  include Hours

  belongs_to :project
  # The campaign this ship counts for; nil when none was active.
  belongs_to :campaign_enrollment, optional: true
  has_many :hour_reviews, dependent: :nullify
  has_one :check_run, class_name: "ProjectCheckRun", dependent: :nullify
  # Shares the project's blob rather than copying it; a blob still attached here is never purged.
  has_one_attached :screenshot do |attachable|
    attachable.variant :card, resize_to_limit: [ 960, 600 ], format: :webp
  end

  enum :verdict, { pending: 0, approved: 1, rejected: 2, reverted: 3 }, validate: true

  validates :tracked_seconds, numericality: { greater_than_or_equal_to: 0, only_integer: true }
  validates :ai_seconds, :art_seconds, :lapse_seconds, :art_overlap_seconds, numericality: { greater_than_or_equal_to: 0, only_integer: true },
            allow_nil: true

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  # The newest approved ship of each project that is still up.
  scope :listed, -> {
    approved.where(id: unscoped.approved.select("MAX(id)").group(:project_id))
            .joins(:project).where(projects: { deleted_at: nil })
  }

  def self.open!(project, at:)
    snapshot = project.ship_snapshots.create!(
      window_start_at: project.next_window_start_at, window_end_at: at,
      counting_start_on: project.user.counting_start_on,
      campaign_enrollment: project.user.campaign_enrollments.active.first,
      links: project.hackatime_links.map { |link| { "name" => link.hackatime_project_name } },
      **project.slice(:title, :description, :repo_url, :demo_url).symbolize_keys
    )
    snapshot.screenshot.attach(project.screenshot.blob) if project.screenshot.attached?
    snapshot
  end

  def decide!(verdict, at: Time.current) = update!(verdict: verdict, decided_at: at)

  def screenshot_viewable? = screenshot.attachment&.persisted? || false

  def screenshot_card = attachment_for_display(:screenshot, :card)

  def fetched? = fetched_at.present?

  def failed? = fetch_error.present?

  def link_names = links.map { |link| link["name"] }

  def window_ai_seconds = [ ai_seconds.to_i, tracked_seconds ].min

  UNACCOUNTED_LAPSE_MARGIN = 15.minutes.to_i
  # Hackatime counts a gap between heartbeats longer than this as this long. Lapse leaves it out of a Lookout
  # recording's length, and every recording starts after one such gap. Lapse measures recordings from before Lookout
  # by video length instead, but all of their heartbeats are from before 2026-06-27, earlier than any ship window.
  HACKATIME_GAP_SECONDS = 2.minutes.to_i

  def window = window_start_at...window_end_at

  def devlogs = project.devlogs.where(created_at: window)

  # 1 for the project's first ship; rejected ships count.
  def number = project.ship_snapshots.where("(created_at, id) <= (?, ?)", created_at, id).count

  # A timelapse can record the same Aseprite, Blender or Figma session, so the time both recorded counts once. Hackatime
  # reports the overlap with all timelapses, and a timelapse of an art tool is art, so it all comes off the art ones.
  def window_art_seconds
    extension = art_seconds.to_i
    lapse = lapse_art_seconds
    extension + lapse - [ art_overlap_seconds.to_i, extension, lapse ].min
  end

  # Lapse's own lengths are real recording time, while Hackatime caps the gaps between heartbeats, so the art
  # timelapses get their share of the time Hackatime counted for all of this window's timelapses.
  def lapse_art_seconds
    art = tagged_lapses.art.sum(:duration_seconds)
    total = tagged_lapses.sum(:duration_seconds)
    return art if lapse_seconds.nil? || total.zero?

    [ (lapse_seconds * Rational(art, total)).floor, art ].min
  end

  # Hackatime counts time once when an editor and a timelapse both recorded it, so this is part of the tracked total.
  def window_lapse_seconds = lapse_seconds.to_i.clamp(0, tracked_seconds)

  def tagged_lapse_seconds = tagged_lapses.sum(:duration_seconds)

  # Each art timelapse's share of lapse_art_seconds, in recording order.
  def art_lapse_seconds_by_id
    art = tagged_lapses.art.order(:recorded_at, :id).pluck(:lapse_id, :duration_seconds)
    total = art.sum(&:last)
    return {} if total.zero?

    art.to_h { |id, seconds| [ id, (lapse_art_seconds * Rational(seconds, total)).floor ] }
  end

  # Nil for fetches from before the split by language was recorded.
  def art_seconds_by_language
    return nil if links.none? { |row| row.key?("art_languages") }

    links.each_with_object(Hash.new(0)) do |row, totals|
      row["art_languages"].to_h.each { |language, seconds| totals[language] += seconds.to_i }
    end
  end

  # Hackatime counted timelapse time that no tagged timelapse accounts for: unlisted ones Lapse didn't return,
  # deleted ones, or ones still to tag.
  def lapse_seconds_unaccounted?
    allowance = UNACCOUNTED_LAPSE_MARGIN + (tagged_lapses.count * HACKATIME_GAP_SECONDS)
    lapse_seconds.to_i > tagged_lapse_seconds + allowance
  end

  # Fetches from before the art cap have none of the figures it needs.
  def art_figures_fetched? = !art_seconds.nil? && !lapse_seconds.nil? && !art_overlap_seconds.nil?

  # A failed fetch is left for the reviewer to retry, so a Hackatime outage doesn't slow every page view.
  def fetch_missing_art_figures!
    fetch! if pending? && fetched? && !failed? && !art_figures_fetched?
  end

  def tracked_hours = hours(tracked_seconds)

  def ai_hours = hours(window_ai_seconds)

  def ai_share = tracked_seconds.zero? ? 0.0 : (window_ai_seconds.to_f / tracked_seconds)

  def fetch! = Hackatime::SnapshotFetch.call(self)

  def relink!(names)
    return if names.sort == link_names.sort

    update!(links: names.map { |name| { "name" => name } }, tracked_seconds: 0, ai_seconds: nil, art_seconds: nil,
            lapse_seconds: nil, art_overlap_seconds: nil, fetched_at: nil, fetch_error: nil)
    ShipSnapshotFetchJob.perform_later(id)
  end

  def record_fetch!(rows)
    update!(links: rows,
            tracked_seconds: rows.sum { |row| row["seconds"].to_i },
            ai_seconds: rows.sum { |row| row["ai_seconds"].to_i },
            art_seconds: rows.sum { |row| row["art_seconds"].to_i },
            lapse_seconds: rows.sum { |row| row["lapse_seconds"].to_i },
            art_overlap_seconds: rows.sum { |row| row["art_overlap_seconds"].to_i },
            fetched_at: Time.current, fetch_error: nil)
  end

  private

  def tagged_lapses = LapseClassification.where(project: project).recorded_within(window)
end
