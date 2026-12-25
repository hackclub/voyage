# frozen_string_literal: true

# Hours gating lives on Devlog.gate, not here, so the form and the rule can never disagree.
class DevlogsController < ApplicationController
  before_action :set_project
  before_action :set_devlog, only: %i[edit update destroy]
  before_action :block_while_in_review, only: %i[edit update destroy]
  before_action :block_after_approval, only: %i[edit update destroy]
  before_action :block_when_locked
  before_action :block_when_suspended, only: :create

  throttle to: 10, within: 1.minute, only: %i[create update], by: -> { current_user.id }, with: -> { throttled_form }

  def create
    # The cached total can be hours old, and stamping it would count earlier time as time after this devlog.
    Hackatime::Refresher.call(@project)
    @devlog = @project.devlogs.new(devlog_params)
    draft = @project.devlog_draft
    @devlog.media.attach(draft.media.blobs) if draft&.media&.attached?

    if choose_timelapses(@devlog) && @devlog.save
      classify_timelapses
      draft&.destroy_keeping_media!
      # The streak sweep only pulls today's time at 18:00 and 23:00 local, so a late-night devlog would show no time until evening.
      StreaksBackfillJob.perform_later(current_user.id, recheck: true) if current_user.hackatime_connected?
      redirect_to @project, notice: "Devlog posted on #{@project.title.truncate(60)}."
    else
      @tour = false
      @devlog_tour = false
      render "projects/show", status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    chosen = choose_timelapses(@devlog)
    if chosen && @devlog.edit!(devlog_params)
      classify_timelapses
      redirect_to project_path(@project, anchor: "devlog_#{@devlog.id}"), notice: "Devlog on #{@project.title.truncate(60)} was updated."
    else
      @devlog.assign_attributes(devlog_params.except(:media)) unless chosen
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @devlog.destroy!
    redirect_to @project, notice: "Devlog deleted. Its tracked time carries over to your next devlog.", status: :see_other
  end

  private

  # An empty file list must leave the current media alone, since assigning one replaces them all.
  def devlog_params
    permitted = params.require(:devlog).permit(:body, :link, media: [])
    # Strings would be read as signed blob ids, which attach someone else's uploads.
    permitted[:media] = Array(permitted[:media]).grep(ActionDispatch::Http::UploadedFile)
    permitted.delete(:media) if permitted[:media].empty?
    permitted
  end

  # No `lapse_ids` key means the picker never loaded, so the current timelapses stay.
  def choose_timelapses(devlog)
    return true unless params[:devlog]&.key?(:lapse_ids)

    ids = Array(params.dig(:devlog, :lapse_ids)).map(&:to_s).compact_blank.uniq
    if ids.empty?
      devlog.choose_timelapses([])
      return true
    end

    unless current_user.lapse_connected?
      devlog.errors.add(:base, "Connect Lapse again to attach timelapses.")
      return false
    end

    result = Lapse::AttachableTimelapses.call(@project, devlog: (devlog if devlog.persisted?))
    unless result.ok?
      devlog.errors.add(:base, "Couldn't reach Lapse. Try again in a minute.")
      return false
    end

    chosen = result.selectable.index_by(&:id).values_at(*ids)
    if chosen.include?(nil)
      devlog.errors.add(:base, "One of those timelapses can't go on this devlog. Reload the page and choose again.")
      return false
    end

    @classify = chosen_kinds(chosen, devlog)
    if @classify.nil?
      devlog.errors.add(:base, "Choose art, hardware or other for each timelapse.")
      return false
    end

    devlog.choose_timelapses(chosen)
    true
  end

  # Nil when a newly added timelapse has neither a kind in the form nor one saved already. Ones attached before
  # tagging existed are left for the reviewer.
  def chosen_kinds(chosen, devlog)
    given = params.dig(:devlog, :lapse_kinds)
    given = given.respond_to?(:to_unsafe_h) ? given.to_unsafe_h : {}
    saved = LapseClassification.where(project: @project, lapse_id: chosen.map(&:id)).pluck(:lapse_id).to_set
    saved.merge(devlog.timelapses.map(&:lapse_id)) if devlog.persisted?

    chosen.filter_map do |timelapse|
      kind = given[timelapse.id]
      next [ timelapse, kind ] if LapseClassification.kind_names.include?(kind)
      return nil unless saved.include?(timelapse.id)
    end
  end

  def classify_timelapses
    Array(@classify).each do |timelapse, kind|
      LapseClassification.record!(project: @project, timelapse: timelapse, kind: kind, by: current_user)
    end
  end

  def set_project = @project = current_user.projects.find(params[:project_id])

  def set_devlog = @devlog = @project.devlogs.find(params[:id])

  def block_while_in_review
    return unless @project.submitted?

    redirect_to @project, alert: "Devlogs can't be edited while the project is being reviewed."
  end

  # A reviewed devlog is part of the record the approval was given on.
  def block_after_approval
    return if @devlog.pending?

    redirect_to @project, alert: "Reviewed devlogs can't be edited."
  end

  def block_when_locked
    return unless submissions_locked?

    redirect_to @project, alert: settings.default_locked_message
  end

  def block_when_suspended
    redirect_to @project, alert: SUSPENDED_ALERT if current_user.suspended?
  end
end
