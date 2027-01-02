# frozen_string_literal: true

module Review
  class UnifiedReviewsController < BaseController
    before_action :require_admin!
    before_action :set_review, except: :index
    before_action :refuse_own_project, only: %i[submit revert return_review correct_hours message reexport]

    TABS = %w[awaiting submitted returned reverted not_exported].freeze

    NO_ADDRESS = "The Airtable record for this round has no address. Fill it in on Airtable before you submit it to the Unified DB."

    def index
      @tab = params[:tab].presence_in(TABS) || "awaiting"
      @counts = tab_counts
      @reviews = paginate(scope_for(@tab).newest_first.includes(:reviewer, project_including_deleted: :user))
      @stats = reviewer_stats if params[:stats].present?
      @current_round_ids = current_round_ids(@reviews) if @tab == "not_exported"
    end

    def show
      @revertible = !@review.reverted? && @review.current_round?
      @record = Airtable::YswsRecord.fetch(@review)
      @web_url = begin
        @record.web_url
      rescue Airtable::Client::Error
        nil
      end
    rescue Airtable::Client::Error => e
      @airtable_error = e.message
    end

    def submit
      return refuse "A reverted round can't be submitted." if @review.reverted?
      return refuse "This round was already submitted." if @review.unified_submitted?
      return refuse NO_ADDRESS if Airtable::YswsRecord.fetch(@review).address_missing?

      Airtable::YswsRecord.submit!(@review)
      @review.update!(unified_submitted_at: Time.current, unified_submitted_by_id: current_user.id)
      AdminAction.record(actor: current_user, target: @review.project,
                         action: "unified_review.submit",
                         changes: { "hour_review_id" => @review.id })
      redirect_to review_unified_review_path(@review), notice: "Submitted to the Unified DB."
    rescue Airtable::Client::Error
      refuse "Airtable couldn't be updated, so nothing was submitted. Try again."
    end

    def revert
      reason = params[:reason].to_s.strip
      return refuse "A revert needs a reason. The submitter reads it." if reason.blank?
      return refuse "That reason is too long." if reason.length > 2_000

      return refuse "Only the latest approved round can be reverted." unless @review.current_round?

      remove = @review.exported? && ActiveModel::Type::Boolean.new.cast(params[:remove_airtable])
      if @review.project.revert!(actor: current_user, reason: reason, remove_airtable: remove, round_id: @review.id)
        if remove
          redirect_to review_project_path(@review.project),
                      notice: "Approval reverted and its YSWS record deleted."
        else
          redirect_to back_path, notice: "Approval reverted."
        end
      else
        refuse "This approval was already reverted."
      end
    rescue Airtable::Client::Error
      refuse "The Airtable record couldn't be deleted, so nothing was reverted. Try again."
    end

    def return_review
      reason = params[:reason].to_s.strip
      return refuse "A return needs a reason. The reviewer reads it." if reason.blank?
      return refuse "That reason is too long." if reason.length > 2_000
      return refuse "This round is already returned." if @review.open_return

      review_return = ReviewReturn.create!(hour_review: @review, requested_by: current_user,
                                           reason: reason)
      @review.project.events.create!(actor: current_user, kind: :returned,
                                     visibility: :internal, body: reason,
                                     details: { "hour_review_id" => @review.id })
      Notices.review_returned(review_return)
      redirect_to review_unified_review_path(@review), notice: "Returned to the reviewer."
    rescue ActiveRecord::RecordNotUnique
      # Two admins (or a double-click) raced past the open_return check.
      refuse "This round is already returned."
    end

    def correct_hours
      reason = params[:reason].to_s.strip
      hours = params[:approved_hours].to_s.strip
      member_reason = params[:member_reason].to_s.strip
      return refuse "A correction needs a reason." if reason.blank?
      return refuse "Write a reason for the member too." if member_reason.blank?
      return refuse "That reason is too long." if reason.length > 2_000 || member_reason.length > 500
      return refuse "The hours have to be a number." unless hours.match?(/\A\d+(\.\d+)?\z/)
      return refuse "Only the latest approved round can be corrected, and not after it was reverted." unless @review.correctable?

      if @review.correct_hours!(seconds: (hours.to_f * 3600).round, by: current_user, reason: reason,
                                member_reason: member_reason)
        notice = if @review.unified_submitted?
          "Hours corrected in Voyage and Airtable. The Unified DB record wasn't changed, so update it by hand."
        else
          "Hours corrected, in Airtable too."
        end
        redirect_to review_unified_review_path(@review), notice: notice
      else
        refuse @review.errors.full_messages.to_sentence.presence || "That couldn't be saved."
      end
    rescue Airtable::Client::Error
      refuse "Airtable couldn't be updated, so nothing was changed. Try again."
    end

    def message
      text = params[:text].to_s.strip
      return refuse "Write the message first." if text.blank?
      return refuse "That message is too long." if text.length > 2_000

      to_reviewer = params[:recipient] == "reviewer"
      recipient = to_reviewer ? @review.reviewer : @review.project.user
      return refuse "This round has no reviewer on record." if recipient.nil?

      Notices.unified_message(recipient, text: text, project: @review.project,
                              to_reviewer: to_reviewer)
      if to_reviewer
        @review.project.events.create!(actor: current_user, kind: :commented, visibility: :internal,
                                       body: "[to the reviewer] #{text}")
      else
        @review.project.events.create!(actor: current_user, kind: :commented, visibility: :shared, body: text)
      end
      redirect_to review_unified_review_path(@review), notice: "Message sent."
    end

    def reexport
      return refuse "This round is already exported." if @review.exported?
      return refuse "A reverted round can't be exported." if @review.reverted?
      return refuse "This payout is held, so the round can't be exported yet." if @review.payout_held?
      return refuse "The YSWS base isn't configured." unless Airtable::YswsExport.configured?
      return refuse "This round is already exported." unless Airtable::YswsExport.call(@review)

      AdminAction.record(actor: current_user, target: @review.project, action: "unified_review.reexport",
                         changes: { "hour_review_id" => @review.id })
      redirect_to review_unified_reviews_path(tab: "not_exported"), notice: "Exported."
    rescue Airtable::Client::Error
      refuse "Airtable couldn't be reached, so nothing was exported. Try again."
    end

    private

    def refuse(message) = reject_form(message, back_path)

    def current_round_ids(reviews)
      HourReview.live.where(project_id: reviews.map(&:project_id))
                .select("DISTINCT ON (project_id) id").order(:project_id, created_at: :desc, id: :desc)
                .map(&:id).to_set
    end

    def back_path
      @review.exported? ? review_unified_review_path(@review) : review_unified_reviews_path(tab: "not_exported")
    end

    def refuse_own_project
      return unless @review.project.user_id == current_user.id && !current_user.can_review_own_work?

      refuse "You can't change the review of your own project."
    end

    def set_review
      rounds = action_name.in?(%w[reexport revert]) ? HourReview.all : HourReview.exported
      @review = rounds.joins(:project).includes(:reviewer, project: :user).find(params[:id])
    end

    # The join leaves out rounds whose project was deleted.
    def scope_for(tab)
      rounds = params[:deleted].present? ? HourReview.all : HourReview.joins(:project)
      return rounds.in_state(:not_exported) if tab == "not_exported"

      rounds.exported.in_state(tab == "awaiting" ? :awaiting_second_pass : tab)
    end

    def tab_counts = TABS.index_with { |tab| scope_for(tab).count }

    def reviewer_stats
      approvals = ProjectEvent.where(kind: :approved).group(:actor_id).count
      rejections = ProjectEvent.where(kind: :rejected).group(:actor_id).count
      reverted = HourReview.reverted.group(:reviewer_id).count
      returns = ReviewReturn.joins(:hour_review).group("hour_reviews.reviewer_id").count
      open_returns = ReviewReturn.open.joins(:hour_review).group("hour_reviews.reviewer_id").count

      User.reviewers.order(:name).map do |reviewer|
        { reviewer: reviewer,
          approved: approvals.fetch(reviewer.id, 0),
          rejected: rejections.fetch(reviewer.id, 0),
          reverted: reverted.fetch(reviewer.id, 0),
          returned: returns.fetch(reviewer.id, 0),
          open_returns: open_returns.fetch(reviewer.id, 0) }
      end.sort_by { |row| -(row[:approved] + row[:rejected]) }
    end
  end
end
