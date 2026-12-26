# frozen_string_literal: true

module Ui
  class TimelineEntryComponent < BaseComponent
    ENTRY = {
      "shipped" => { glyph: "⚑", tone: :gold, verb: "shipped this" },
      "reshipped" => { glyph: "⚑", tone: :gold, verb: "shipped this again" },
      "commented" => { glyph: "✎", tone: :grape, verb: "left a private comment" },
      "devlogged" => { glyph: "✎", tone: :gold, verb: "wrote a devlog" },
      "rejected" => { glyph: "✖", tone: :red, verb: "rejected this" },
      "approved" => { glyph: "✔", tone: :green, verb: "approved this" },
      "justified" => { glyph: "⚖", tone: :grape, verb: "recorded a justification" },
      "flagged" => { glyph: "⚠", tone: :red, verb: "flagged this for an admin" },
      "unflagged" => { glyph: "↩", tone: :neutral, verb: "put this back in the queue" },
      "hours" => { glyph: "⧗", tone: :grape, verb: "set the hours this was approved for" },
      "edited" => { glyph: "±", tone: :neutral, verb: "changed" },
      "deleted" => { glyph: "⊘", tone: :red, verb: "deleted this project" },
      "restored" => { glyph: "↺", tone: :green, verb: "restored this project" },
      "reverted" => { glyph: "⊘", tone: :red, verb: "reverted the approval" },
      "returned" => { glyph: "↩", tone: :red, verb: "spotchecked and returned this to the reviewer" },
      "assigned" => { glyph: "@", tone: :sky, verb: "tagged a reviewer" },
      "unassigned" => { glyph: "@", tone: :neutral, verb: "untagged a reviewer" },
      "checks_overridden" => { glyph: "✔", tone: :grape, verb: "overrode failed automated checks" }
    }.freeze

    FALLBACK = { glyph: "·", tone: :neutral, verb: "did something" }.freeze

    FIELD_ORDER = %w[title description repo_url demo_url screenshot].freeze

    def initialize(event:, connected: true, reviewable: false, devlogs: nil,
                   hour_reviews: nil, paid_ids: nil, latest_answered_id: nil, owner: nil,
                   ship_note_revisions: nil, ship_note_editable: false)
      @event = event
      @connected = connected
      @reviewable = reviewable
      @owner = owner
      @devlogs = devlogs
      @hour_reviews = hour_reviews
      @paid_ids = paid_ids
      @latest_answered_id = latest_answered_id
      @ship_note_revisions = ship_note_revisions.to_a
      @ship_note_editable = ship_note_editable
    end

    private

    attr_reader :event, :ship_note_revisions

    def ship_note_editable? = @ship_note_editable

    def connected? = @connected

    def entry
      return ENTRY["commented"].merge(verb: "left a comment") if event.commented? && event.shared?

      ENTRY.fetch(event.kind, FALLBACK)
    end

    def glyph_classes
      tone = entry[:tone]
      class_names("timeline-entry__glyph", "chip", ("chip--#{tone}" unless tone == :neutral))
    end

    # Never blank unless the reader is the actor: an unattributed entry would silently read as the participant's own doing.
    def actor_name = event.actor ? helpers.user_link(event.actor, class: "font-medium") : Keep::NAME

    def own? = @owner.present? && event.actor == @owner

    def devlog
      return nil unless event.devlogged?
      return @devlog if defined?(@devlog)

      id = event.details&.dig("devlog_id")
      @devlog = @devlogs ? @devlogs[id] : Devlog.find_by(id: id)
    end

    # Looked up by id, not by time, so two same-day approvals of a reship each show the right hours.
    def hour_review
      return nil unless event.approved?
      return @hour_review if defined?(@hour_review)

      id = event.details&.dig("hour_review_id")
      @hour_review = @hour_reviews ? @hour_reviews[id] : HourReview.find_by(id: id)
    end

    def editable?
      return false if @reviewable || devlog.nil?

      devlog.user_id == helpers.current_user&.id
    end

    def answerable?
      return false unless @reviewable && devlog&.answerable?

      reader = helpers.current_user
      return false if reader.blank? || !reader.can_review?
      return false unless devlog.project.decidable_by?(reader)

      devlog.user_id != reader.id || reader.can_review_own_work?
    end

    def undoable?
      return false unless @reviewable && devlog.present? && !devlog.pending?

      reader = helpers.current_user
      return false if reader.blank? || !reader.can_review?

      !devlog_paid? && devlog_latest_answer? && devlog.project.decidable?
    end

    def devlog_paid?
      @paid_ids ? @paid_ids.include?(devlog.id) : devlog.paid?
    end

    def devlog_latest_answer?
      @latest_answered_id ? @latest_answered_id == devlog.id : devlog.latest_answer?
    end

    def undo_button
      return nil unless undoable?

      render Ui::ButtonComponent.new(:ghost, size: :sm, method: :delete,
                                     href: helpers.undo_review_project_devlog_path(devlog.project, devlog),
                                     label: "Undo")
    end

    def unanswered? = @reviewable && devlog&.pending?

    def diff_rows
      details = event.details.presence || {}
      details.sort_by { |field, _| FIELD_ORDER.index(field) || FIELD_ORDER.size }
    end

    def field_label(field) = field.humanize.sub(/\burl\b/i, "URL")

    def headline
      return assignment_headline if event.assigned? || event.unassigned?
      return entry[:verb] unless event.edited?

      "changed #{diff_rows.map { |field, _| field_label(field).downcase }.to_sentence}"
    end

    # The name is read from `details`, written with the event, so a renamed or
    # deleted account still reads as it did at the time.
    def assignment_headline
      name = event.details&.dig("reviewer_name")
      return entry[:verb] if name.blank?

      event.assigned? ? "tagged #{name} for review" : "untagged #{name}"
    end
  end
end
