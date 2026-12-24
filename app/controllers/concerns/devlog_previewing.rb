# frozen_string_literal: true

# Builds what the draft preview and the edit preview both show, without saving anything.
module DevlogPreviewing
  extend ActiveSupport::Concern

  private

  def previewable_link(link) = (link if link.to_s.match?(HttpUrl::FORMAT))

  def mentioned_in(body)
    Mentions.users_in(body).and(User.publicly_visible).where.not(id: current_user.id)
  end

  def chosen_timelapses(ids, devlog: nil)
    return [] if ids.empty?
    return without_timelapses("Connect Lapse again to attach timelapses.") unless current_user.lapse_connected?

    result = Lapse::AttachableTimelapses.call(@project, devlog: devlog)
    return without_timelapses("Couldn't reach Lapse. Your timelapses aren't shown here.") unless result.ok?

    chosen = result.selectable.index_by(&:id).values_at(*ids)
    if chosen.include?(nil)
      @lapse_notice = "One of those timelapses can't go on this devlog. Reload the page and choose again."
    end

    chosen.compact.map { |timelapse| DevlogTimelapse.new(DevlogTimelapse.attributes_from(timelapse)) }
          .sort_by(&:recorded_at)
  end

  def without_timelapses(notice)
    @lapse_notice = notice
    []
  end
end
