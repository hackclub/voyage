# frozen_string_literal: true

module Review
  class ProjectsController < BaseController
    before_action :set_project, only: %i[show fetch_hours]

    throttle to: 6, within: 1.minute, only: :fetch_hours, by: -> { current_user.id },
             with: -> { redirect_to review_project_path(params[:id]), alert: "Try again in a moment." }

    LISTS = %w[waiting flagged rejected approved reviewed].freeze

    def index
      filtered = tag_filtered(scope).without_default_tutorials
      mine = review_queue.mine(filtered)
      flagged = filtered.flagged
      lists = {
        "waiting" => review_queue.others(filtered),
        # Visible to every reviewer, but only an admin, or a reviewer an admin tags, can act on it.
        # An approved one stays here while its payout waits on an admin, such as for an hours deduction.
        "flagged" => flagged.submitted.or(flagged.awaiting_release),
        "rejected" => decided(filtered.rejected, :rejected),
        "approved" => decided(filtered.approved, :approved),
        "reviewed" => filtered.where(id: ProjectEvent.where(actor: current_user, kind: %i[approved rejected]).select(:project_id))
                              .order(updated_at: :desc)
      }
      @counts = lists.transform_values(&:count)
      @list = params[:list].presence_in(LISTS) || "waiting"
      @counts["waiting"] += mine.count
      if @list == "waiting"
        @mine = arranged(mine).to_a if params[:page].to_i <= 1
        claimed_last = review_queue.claimed_last
        @summary = queue_summary(review_queue.all(filtered))
      elsif @list == "flagged"
        # Only an admin's decision is left on these.
        admin_review = flagged.awaiting_admin_release
        @admin_review = arranged(admin_review).to_a
        lists["flagged"] = lists["flagged"].where.not(id: admin_review.select(:id))
      end
      @projects = paginate(review_queue.arrange(lists[@list], after_group: claimed_last))
      @reship_ids = reship_ids(@projects, @mine.to_a, @admin_review.to_a)
      @flag_reasons = @list == "flagged" ? Project.flag_reasons([ *@admin_review, *@projects ]) : {}
      returns = ReviewReturn.open.newest_first.joins(:hour_review)
                            .where(hour_reviews: { reviewer_id: current_user.id })
                            .includes(hour_review: :project_including_deleted).to_a
      deleted, kept = returns.partition { it.hour_review.project_including_deleted.deleted? }
      @deleted_returns = deleted.size
      @returns_to_me = params[:deleted].present? ? returns : kept
      @unanswered_comments = paginate(ReviewComment.awaiting_reply.includes(:author, project_event: :project).oldest_first,
                                      param: :comments_page, per: 5)
      @closed_comment = ReviewComment.find_by(id: flash[:closed_comment_id]) if flash[:closed_comment_id]
    end

    def show
      @project.current_ship_snapshot&.fetch_missing_art_figures!
      # The hours box is filled from the stored lengths, so it has to match what approving will work out.
      LapseClassification.refresh_unprocessed!(@project)
      @decision = ReviewDecision.new(project: @project, reviewer: current_user)
      @events = @project.events.where(kind: Ui::TimelineComponent::KEPT_KINDS).includes(:actor)
      @last_reship_at = @project.events.where(kind: :reshipped).maximum(:created_at)
      @open_return = open_return_for(@project)
      @queue_position = @project.review_queue_position
      @queue_total = Project.awaiting_review.count if @queue_position
      @active_kind = params[:review_kind].presence_in(%w[comment approve reject flag unflag]) ||
                     (@project.decidable_by?(current_user) ? "approve" : "comment")
      @project.claim!(current_user) if @project.can_claim?(current_user)
    end

    def fetch_hours
      snapshot = @project.current_ship_snapshot
      return redirect_to review_project_path(@project), alert: "This project has no ship to fetch hours for." if snapshot.nil?

      result = snapshot.fetch!
      if result.ok?
        redirect_to review_project_path(@project), notice: "Hackatime hours fetched."
      else
        redirect_to review_project_path(@project), alert: "Couldn't fetch: #{result.error}"
      end
    end

    private

    def list_view_cookie = :review_view

    def queue_summary(queue)
      target = Stats::TARGETS.fetch(:median_review_hours)
      seconds = HackatimeLink.where(project_id: queue.select(:id)).sum(:counted_seconds)
      { hours: (seconds / 3600.0).round(2), oldest: queue.order(:shipped_at).first,
        median_hours: Stats::Engagement.median_review_hours,
        target_hours: target, over_target: queue.where(shipped_at: ...target.hours.ago).count }
    end

    def decided(projects, kind)
      projects = projects.where(id: ProjectEvent.where(actor: current_user, kind: kind).select(:project_id)) if params[:mine].present?
      projects.order(updated_at: :desc)
    end

    def scope
      Project.not_draft
             .includes(:user, :claimed_by, :assigned_reviewers, :hackatime_links,
                       { ship_snapshots: :check_run }, screenshot_attachment: AttachedMedia::DISPLAY_PRELOAD)
    end

    def set_project = @project = scope.find(params[:id])

    def reship_ids(*lists)
      ids = lists.flat_map { |list| list.map(&:id) }
      ProjectEvent.reshipped.where(project_id: ids).distinct.pluck(:project_id).to_set
    end

    # Shown to its reviewer and to admins; other reviewers see nothing.
    def open_return_for(project)
      found = ReviewReturn.open.joins(:hour_review)
                          .where(hour_reviews: { project_id: project.id })
                          .newest_first.first
      return nil if found.nil?

      found if admin? || found.hour_review.reviewer_id == current_user.id
    end
  end
end
