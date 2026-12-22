# frozen_string_literal: true

module Admin
  class ProjectsController < BaseController
    throttle to: 120, within: 1.minute, only: %i[index], by: -> { current_user.id },
             with: -> { head :too_many_requests }

    include HackatimeProjects

    before_action :set_project, only: %i[show edit update destroy restore release reopen
                                         reject_permanently allow_reships]
    before_action :set_available_hackatime_projects, only: %i[edit update]
    before_action :refuse_own_project, only: %i[update destroy restore release reopen
                                                reject_permanently allow_reships]

    def index
      @projects = Project.including_deleted.newest_first
                         .includes(:user, :hackatime_links, screenshot_attachment: AttachedMedia::DISPLAY_PRELOAD)
      @projects = attention_filtered(@projects, params[:filter])
      @projects = @projects.without_default_tutorials if params[:hide_practice] == "1"

      if params[:q].present?
        @projects = @projects.joins(:user).where(
          "projects.title ILIKE :t OR users.email ILIKE :t OR users.name ILIKE :t",
          t: search_term(params[:q])
        )
      end

      @projects = paginate(@projects, per: 50)
    end

    def show
    end

    def edit
    end

    def update
      # Admins can correct a submission after the round closes; participants can't.
      @project.bypass_submission_lock = true

      if @project.update(project_params)
        if @project.edit_trail
          AdminAction.record(actor: current_user, target: @project, action: "project.updated",
                             changes: @project.edit_trail)
        end
        HackatimeRefreshJob.perform_later(@project.id) if @project.user.hackatime_connected?
        if @project.submitted?
          @project.current_ship_snapshot&.relink!(@project.hackatime_links.order(:id).pluck(:hackatime_project_name))
        end
        redirect_to admin_project_path(@project), notice: "Submission updated."
      else
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      reason = params[:reason].to_s.strip
      if reason.empty?
        return redirect_to admin_project_path(@project), status: :see_other,
                                                         alert: "Enter a reason to delete this submission."
      end

      if @project.delete_by!(actor: current_user, reason: reason)
        AdminAction.record(actor: current_user, target: @project, action: "project.deleted",
                           changes: { "reason" => reason })
        redirect_to admin_projects_path, status: :see_other,
                    notice: "Submission deleted. Restore it from its page."
      else
        # Only reachable for an approved submission, which nobody can delete.
        redirect_to admin_project_path(@project), status: :see_other,
                    alert: "An approved submission can't be deleted."
      end
    end

    def restore
      if @project.restore_by!(actor: current_user)
        AdminAction.record(actor: current_user, target: @project, action: "project.restored")
      end
      redirect_to admin_project_path(@project), status: :see_other,
                  notice: "Submission restored."
    end

    def release
      reason = params[:reason].to_s.strip.first(1_000)
      if reason.empty?
        return redirect_to admin_project_path(@project), status: :see_other, alert: "Enter a reason to release the payout."
      end

      if @project.release_by!(actor: current_user, reason: reason)
        redirect_to admin_project_path(@project), status: :see_other, notice: "Payout released."
      else
        redirect_to admin_project_path(@project), status: :see_other, alert: "This project has no payout waiting."
      end
    end

    def reopen
      reason = params[:reason].to_s.strip.first(1_000)
      if reason.empty?
        return redirect_to admin_project_path(@project), status: :see_other, alert: "Enter a reason to reopen it."
      end

      if @project.reopen_rejection!(actor: current_user, reason: reason)
        redirect_to admin_project_path(@project), status: :see_other, notice: "Back in the review queue."
      else
        redirect_to admin_project_path(@project), status: :see_other,
                    alert: "Only a rejection can be reopened, not a reverted approval."
      end
    end

    def reject_permanently
      reason = params[:reason].to_s.strip.first(1_000)
      if reason.empty?
        return redirect_to admin_project_path(@project), status: :see_other, alert: "Enter a reason to reject it permanently."
      end

      if @project.reject_permanently!(actor: current_user, reason: reason)
        redirect_to admin_project_path(@project), status: :see_other, notice: "Project permanently rejected."
      else
        redirect_to admin_project_path(@project), status: :see_other, alert: "This project can't be permanently rejected."
      end
    end

    def allow_reships
      reason = params[:reason].to_s.strip.first(1_000)
      if reason.empty?
        return redirect_to admin_project_path(@project), status: :see_other, alert: "Enter a reason to allow reships."
      end

      if @project.allow_reships!(actor: current_user, reason: reason)
        redirect_to admin_project_path(@project), status: :see_other, notice: "The member can ship this project again."
      else
        redirect_to admin_project_path(@project), status: :see_other, alert: "This project isn't permanently rejected."
      end
    end

    private

    def attention_filtered(projects, filter)
      case filter
      when "integrity_failed" then projects.kept.integrity_failed
      when "payout_held" then projects.kept.awaiting_release
      when "flagged" then projects.kept.where.not(flagged_at: nil)
      when "deleted" then projects.where.not(deleted_at: nil)
      else projects
      end
    end

    def project_params
      super.merge(params.require(:project).permit(:min_hours_waived))
    end

    def set_project
      @project = Project.including_deleted.includes(:user, :hackatime_links).find(params[:id])
    end

    def refuse_own_project
      return unless @project.user_id == current_user.id && !current_user.can_review_own_work?

      redirect_to admin_project_path(@project), status: :see_other, alert: "You can't change the review of your own project."
    end

    def set_available_hackatime_projects
      @available_hackatime_projects = available_hackatime_projects(@project.user)
    end
  end
end
