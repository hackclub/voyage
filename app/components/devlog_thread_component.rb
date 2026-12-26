# frozen_string_literal: true

class DevlogThreadComponent < Ui::BaseComponent
  def initialize(devlog:, viewer:, activity:, project_page:, open: false)
    @devlog = devlog
    @viewer = viewer
    @activity = activity
    @project_page = project_page
    @open = open
  end

  private

  attr_reader :devlog, :viewer, :activity, :project_page, :open

  def comments_id = helpers.dom_id(devlog, :comments)

  def project_comments_href = "#{project_page}##{comments_id}"

  def comment_count = activity.comment_count(devlog)
end
