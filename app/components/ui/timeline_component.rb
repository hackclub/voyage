# frozen_string_literal: true

module Ui
  # Access control is the caller's job, not this component's: it never filters for privacy itself.
  class TimelineComponent < BaseComponent
    Group = Data.define(:key, :label, :kinds, :on)

    # What happened to the work, then what staff did about it, then the paper trail. Edits are
    # off until asked for: they are the noisiest kind and rarely what a reviewer came to read.
    GROUPS = [
      Group.new(key: "ships", label: "Ships and devlogs", on: true,
                kinds: %w[shipped reshipped devlogged approved rejected reverted]),
      Group.new(key: "admin", label: "Admin", on: true,
                kinds: %w[commented justified flagged unflagged returned hours assigned unassigned
                          checks_overridden]),
      Group.new(key: "edits", label: "Edits", on: false,
                kinds: %w[edited deleted restored])
    ].freeze

    KEPT_KINDS = GROUPS.select(&:on).flat_map(&:kinds).freeze

    # `since:` folds everything before that moment (a reship: the earlier rounds); `recent:` folds
    # by count instead. An update still waiting for an answer is never folded either way.
    # `owner:` drops that person's name from their own entries, for a page they are reading about their own work.
    def initialize(events:, empty_message: "Nothing has happened yet.", recent: nil, since: nil,
                   filterable: false, reviewable: false, owner: nil)
      @events = events
      @empty_message = empty_message
      @recent = recent
      @since = since
      @filterable = filterable
      @reviewable = reviewable
      @owner = owner
    end

    private

    attr_reader :empty_message

    def filterable? = @filterable

    def reviewable? = @reviewable

    def wrapper_attrs
      return {} unless filterable?

      { data: { controller: "timeline-filter",
                timeline_filter_groups_value: GROUPS.to_h { |g| [ g.key, g.kinds ] }.to_json } }
    end

    def events = @loaded ||= @events.to_a

    def devlogs
      @devlogs ||= begin
        ids = events.filter_map { |event| event.details&.dig("devlog_id") if event.devlogged? }
        Devlog.where(id: ids).includes(:project, :reviewer, :timelapses, media_attachments: AttachedMedia::DISPLAY_PRELOAD)
               .index_by(&:id)
      end
    end

    def hour_reviews
      @hour_reviews ||= begin
        ids = events.filter_map { |event| event.details&.dig("hour_review_id") if event.approved? }
        HourReview.where(id: ids).index_by(&:id)
      end
    end

    def ship_events = events.select { |event| event.shipped? || event.reshipped? }

    # Only reviewers read the earlier versions.
    def ship_note_revisions
      return {} unless reviewable?

      @ship_note_revisions ||= ShipNoteRevision.where(project_event_id: ship_events.map(&:id)).order(:id)
                                               .group_by(&:project_event_id)
    end

    def editable_ship_note_id
      return @editable_ship_note_id if defined?(@editable_ship_note_id)

      project = ship_events.first&.project
      editable = !reviewable? && @owner.present? && @owner == helpers.current_user &&
                 !helpers.submissions_locked? && project&.ship_note_editable?
      @editable_ship_note_id = editable ? project.latest_ship_event.id : nil
    end

    def paid_devlog_ids
      @paid_devlog_ids ||= Devlog.paid_ids(devlogs.keys)
    end

    def latest_answered_devlog_id
      return @latest_answered_devlog_id if defined?(@latest_answered_devlog_id)

      project = devlogs.values.first&.project
      @latest_answered_devlog_id = project && Devlog.latest_answered_id_for(project)
    end

    def folded? = older_events.any?

    def fold_label = @since.present? ? "Show the earlier ships" : "Show previous"

    def older_events
      @older_events ||= if @since.present?
        events.select { |event| event.created_at < @since }.reject { |event| pending_devlog?(event) }
      elsif @recent.present? && events.size > @recent
        events[0...-@recent].reject { |event| pending_devlog?(event) }
      else
        []
      end
    end

    def recent_events = events - older_events

    def pending_devlog?(event)
      event.devlogged? && devlogs[event.details&.dig("devlog_id")]&.pending?
    end

    def first_pending_anchor
      return nil unless reviewable?

      events.find { |event| pending_devlog?(event) }&.anchor
    end

    def pending_count = reviewable? ? events.count { |event| pending_devlog?(event) } : 0

    def groups = GROUPS
  end
end
