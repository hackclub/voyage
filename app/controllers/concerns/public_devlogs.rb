# frozen_string_literal: true

# 404 rather than 403 for a devlog on a hidden project: whether it exists is not the requester's business.
module PublicDevlogs
  extend ActiveSupport::Concern

  private

  def set_devlog
    @devlog = Devlog.includes(project: :user).find_by(id: params[:devlog_id])
    raise ActionController::RoutingError, "Not Found" unless @devlog&.project&.publicly_viewable?
  end

  def devlog_page(anchor = nil)
    project_path(@devlog.project, anchor: anchor || helpers.dom_id(@devlog))
  end

  # A redirect would reload the feed from its first page and drop everything scrolled in below it.
  def replace_thread_or_back(anchor = nil)
    respond_to do |format|
      format.turbo_stream do
        activity = DevlogActivity.for(@devlog, viewer: current_user, all_comments: from_project_page?)
        thread = DevlogThreadComponent.new(devlog: @devlog, viewer: current_user, activity: activity,
                                           project_page: project_path(@devlog.project), open: true)
        render turbo_stream: turbo_stream.replace(helpers.dom_id(@devlog, :thread), thread)
      end
      format.html { back_to_devlog(anchor) }
    end
  end

  def from_project_page?
    back = url_from(request.referer)
    back.present? && URI.parse(back).path == project_path(@devlog.project)
  end

  def back_to_devlog(anchor = nil, **options)
    anchor ||= helpers.dom_id(@devlog)
    back = url_from(request.referer)
    redirect_to back ? "#{back.split('#').first}##{anchor}" : devlog_page(anchor), **options
  end
end
