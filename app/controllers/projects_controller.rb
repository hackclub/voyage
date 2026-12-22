# frozen_string_literal: true

class ProjectsController < ApplicationController
  include HackatimeProjects

  AGED_OUT_MESSAGE = "You're over 18, so you can't start new projects. " \
                     "You can still finish and ship what you've started, and spend your coins."

  # Attributes the project form shows an error under; anything else needs the toast.
  FIELD_ERRORS = %i[title description repo_url demo_url screenshot].freeze

  DEVLOGS_PER = 20

  # The project page is public: the owner gets their own view, everyone else the public one.
  skip_before_action :require_authentication!, only: :show
  before_action :set_project, only: %i[edit update destroy refresh ship]
  before_action :block_when_locked, only: %i[new create edit update destroy refresh ship]
  before_action :block_when_aged_out, only: %i[new create]
  before_action :require_owner_editable!, only: %i[update destroy]

  throttle to: 6, within: 1.minute, only: :refresh, name: "refresh", by: -> { current_user.id },
           with: -> { throttled_form }
  throttle to: 20, within: 1.minute, only: %i[create update], name: "write", by: -> { current_user.id },
           with: -> { throttled_form }

  def index
    @projects = paginate(current_user.projects.real.newest_first.includes(:hackatime_links, screenshot_attachment: AttachedMedia::DISPLAY_PRELOAD),
                         per: 24)
    @tutorial_project = current_user.tutorial_project
  end

  def show
    return head(:not_acceptable) unless request.format.html?

    @project = Project.find_by(id: params[:id])
    @preview = own_page? && params[:view] == "public"
    @card_digest = ProjectShareCard.digest_for(@project) if @project
    return show_public if @preview || !own_page?

    @outcome = Outcome.for(@project)
    @celebrate = @outcome.present? && @project.outcome_seen_key != @outcome.key
    @project.update_column(:outcome_seen_key, @outcome.key) if @celebrate && !impersonating?
    # With the devlog form open, its payout frame refreshes Hackatime instead.
    HackatimeRefreshJob.enqueue_for_view(@project) unless impersonating? || devlog_form_shown?

    if current_user.tour_seen_at.nil? && current_user.projects.real.count <= 1
      @tour_steps = Ui::TourComponent.show_steps(@project, current_user)
    end
    @devlog_replay = params[:tour] == "devlog"
    @devlog = @project.devlogs.new(@project.devlog_draft&.slice(:body, :link))
    @devlog_tour = @devlog_replay ||
                   (current_user.tour_seen_at.present? && current_user.devlog_tour_seen_at.nil?)
    return unless @project.submitted?

    @queue_position = @project.review_queue_position
    @review_wait_hours = Stats::Engagement.median_review_hours
  end

  def new
    @tutorial = tutorial_project?
    return redirect_to current_user.tutorial_project if current_user.tutorial_project&.draft?

    @starters = Onboarding.starters_for(current_user.experience_level)
    @starter = @starters.find { |starter| starter[:key] == params[:starter] } if idea_answer == "no"
    @project = current_user.projects.new(@tutorial ? Project::TUTORIAL_FIELDS : @starter.to_h.slice(:title, :description))
    @first = !@tutorial && first_project?
    @idea = idea_answer
    @ready = @tutorial || ready_to_start?
    @gate = @first && !@ready
    @available_hackatime_projects = available_hackatime_projects
    record_first_project_steps if @first
  end

  def create
    tutorial = tutorial_project?
    first = !tutorial && first_project?
    @project = current_user.projects.new(project_params)
    if tutorial
      @project.tutorial = true
      @project.attach_tutorial_screenshot
    end

    if @project.save
      refresh_hackatime_after_save
      if tutorial
        redirect_to @project, notice: "Saved. Press Ship to finish the tutorial."
      elsif first
        redirect_to @project,
                    notice: "Saved. Ship your project here when it's finished!"
      else
        redirect_to @project, notice: "Draft saved."
      end
    else
      FunnelEvent.record(current_user, "first_project_form_invalid") if first && !impersonating?
      hidden = (first || tutorial ? %i[screenshot] : []) + (tutorial ? %i[repo_url demo_url] : [])
      flash.now[:alert] = errors_without_a_field(@project, shown: FIELD_ERRORS - hidden)
      @tutorial = tutorial
      @first = first
      @idea = idea_answer || "yes"
      @ready = first || tutorial
      @gate = false
      @starter = Onboarding.starters_for(current_user.experience_level).find { |starter| starter[:key] == params[:starter] }
      @available_hackatime_projects = available_hackatime_projects
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @locked = !@project.owner_editable?
    @available_hackatime_projects = available_hackatime_projects
  end

  def update
    linked_before = @project.hackatime_links.map(&:hackatime_project_name)
    if @project.update(project_params)
      refresh_hackatime_after_save(linked_before: linked_before)
      redirect_to @project, notice: "#{@project.title.truncate(60)} was updated."
    else
      flash.now[:alert] = errors_without_a_field(@project)
      @available_hackatime_projects = available_hackatime_projects
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    if @project.delete_by!(actor: current_user, reason: "Deleted by the owner.")
      redirect_to projects_path, notice: "#{@project.title.truncate(60)} was deleted.", status: :see_other
    else
      redirect_to @project, alert: "Approved projects can't be deleted.", status: :see_other
    end
  end

  def ship
    return ship_tutorial if @project.tutorial?

    summary = params.dig(:project, :reship_summary).to_s.strip
    run = @project.check_runs.newest_first.first
    problem = @project.ship_problem(summary: summary, check_run: run, acknowledged_checks: acknowledged_checks) ||
              hackatime_problem || tutorial_answer_problem
    return ship_failed(problem) if problem

    if @project.ship!(actor: current_user, tags: ship_tags, summary: summary, check_run: run,
                      acknowledged_checks: acknowledged_checks & run.warnings.map(&:key))
      place = @project.review_queue_position&.ordinalize
      redirect_to @project, notice: "Shipped! #{@project.title.truncate(60)} is #{"#{place} " if place}in the review queue."
    else
      redirect_to @project, alert: "That project is already in the review queue."
    end
  rescue ActiveRecord::RecordInvalid => e
    ship_failed(e.record.errors.full_messages.to_sentence)
  end

  def refresh
    result = Hackatime::Refresher.call(@project)
    if result.ok?
      redirect_to @project, notice: "Hackatime time refreshed."
      StreaksBackfillJob.perform_later(current_user.id)
    else
      redirect_to @project, alert: "Couldn't refresh: #{result.error}"
    end
  end

  private

  def ship_tutorial
    if @project.ship!(actor: current_user)
      redirect_to @project, notice: "You shipped your practice project, nice work! You earned " \
                                    "#{ShopItem::TUTORIAL_PRICE} coins, which is exactly what the tutorial " \
                                    "stickers cost in the shop."
    else
      redirect_to @project, alert: "The tutorial is already finished."
    end
  end

  # The practice project is made once, before the first real one.
  def tutorial_project? = current_user.needs_tutorial_project?

  def first_project? = !current_user.projects.real.exists?

  def idea_answer = params[:idea].presence_in(%w[yes no])

  def record_first_project_steps
    return if impersonating?

    steps = if @gate
      [ [ @idea == "no" ? "first_project_idea_no" : "first_project_question_shown" ] ]
    else
      [ ([ "first_project_idea_yes" ] if @idea == "yes"),
        ([ "first_project_starter_picked", { starter: @starter[:key] } ] if @starter),
        [ "first_project_form_shown" ] ].compact
    end
    steps.each { |key, data| FunnelEvent.record(current_user, key, data || {}) }
  end

  def ready_to_start?
    return false unless first_project? && !tutorial_project?

    idea_answer == "yes" || (idea_answer == "no" && params[:ack].present?)
  end

  def ship_params
    params.fetch(:project, {}).permit(:submitted_elsewhere, :elsewhere_programs, :used_tutorial,
                                      platforms: [], tutorial_links: []).to_h
  end

  def used_tutorial = ship_params["used_tutorial"].presence_in(%w[true false])

  def ship_tags
    tags = ship_params.except("used_tutorial")
    tags["tutorial_links"] = [] if used_tutorial == "false"

    links = helpers.earlier_tutorial_links(@project)
    tags["tutorial_links"] = links + Array(tags["tutorial_links"]) if links.any?
    if (programs = helpers.earlier_elsewhere_programs(@project))
      tags["submitted_elsewhere"] = true
      tags["elsewhere_programs"] = [ programs, tags["elsewhere_programs"].to_s.strip ].compact_blank.uniq.join(", ")
    end
    tags
  end

  # A member with no linked project has no activity days, so a new link needs the earlier days fetched.
  def refresh_hackatime_after_save(linked_before: [])
    return unless current_user.hackatime_connected?

    HackatimeRefreshJob.perform_later(@project.id)
    added = @project.hackatime_links.map(&:hackatime_project_name) - linked_before
    StreaksBackfillJob.perform_later(current_user.id, recheck: added.any?)
  end

  # HackatimeRefreshJob needs a live token, so a ship without one would carry stale hours.
  def hackatime_problem
    return if @project.user.hackatime_connected? || @project.hackatime_links.none?

    "Reconnect Hackatime before shipping, or your hours will be out of date."
  end

  def tutorial_answer_problem
    return if helpers.earlier_tutorial_links(@project).any?

    if used_tutorial.nil?
      "Tell us whether you used a tutorial or guide."
    elsif used_tutorial == "true" && Array(ship_params["tutorial_links"]).compact_blank.empty?
      "Add a link to the tutorial or guide you used."
    end
  end

  def errors_without_a_field(record, shown: FIELD_ERRORS)
    record.errors.reject { |error| shown.include?(error.attribute) }.map(&:full_message).to_sentence.presence
  end

  def acknowledged_checks = Array(params.dig(:project, :acknowledged_checks)).map(&:to_s)

  # A Turbo submission keeps the dialog open with what was typed; the checks frame is
  # re-rendered too, since most failures are about a run that went stale.
  def ship_failed(message)
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: [
          turbo_stream.update("ship-error", helpers.dialog_error(message)),
          turbo_stream.replace("project_checks", partial: "project_checks/frame",
                               locals: { project: @project, run: ProjectCheckRun.reusable_for(@project) })
        ], status: :unprocessable_content
      end
      format.html { redirect_to @project, alert: message }
    end
  end

  # Scoping through current_user is the whole authorization story here.
  def set_project
    @project = current_user.projects.find(params[:id])
  end

  def own_page? = signed_in? && current_user.onboarded? && @project&.user == current_user

  def devlog_form_shown? = !@project.tutorial? && Devlog.open_for?(@project)

  # 404 rather than 403 for a hidden owner's project: whether it exists is not the requester's business.
  def show_public
    raise ActionController::RoutingError, "Not Found" unless @project&.publicly_viewable?

    ships = @project.ship_snapshots.reorder(:created_at, :id).to_a
    @ship_number = params[:ship].to_s[/\A[1-9]\d*\z/]&.to_i
    @ship = ships[@ship_number - 1] if @ship_number
    @ship_markers = @ship ? {} : ship_markers(ships)
    @devlogs = paginate((@ship ? @ship.devlogs : @project.devlogs).unscope(:order).newest_first
                          .includes(:timelapses, media_attachments: AttachedMedia::DISPLAY_PRELOAD), per: DEVLOGS_PER)
    @activity = DevlogActivity.for(@devlogs.to_a, viewer: current_user, all_comments: true)
    render :public
  end

  # Keyed by the newest devlog written before each ship, which is the row the ship is listed above;
  # nil holds ships with no devlog before them.
  def ship_markers(ships)
    ships.each_with_index.map do |ship, index|
      anchor = @project.devlogs.unscope(:order).where(created_at: ...ship.window_end_at).newest_first.pick(:id)
      { anchor: anchor, number: index + 1, at: ship.window_end_at }
    end.reverse.group_by { |marker| marker[:anchor] }
  end

  def require_owner_editable!
    return if @project.owner_editable?

    redirect_to @project, alert: "A project can't be edited while it's being reviewed. " \
                                 "Contact a site admin if it needs a change."
  end

  def block_when_locked
    return unless submissions_locked?

    redirect_to projects_path, alert: settings.default_locked_message
  end

  def block_when_aged_out
    return if current_user.can_start_projects?

    redirect_to projects_path, alert: AGED_OUT_MESSAGE
  end
end
