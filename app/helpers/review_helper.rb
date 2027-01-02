# frozen_string_literal: true

module ReviewHelper
  PANEL_MIN_WIDTH = 320

  # Written by panel_resize_controller.js. The stylesheet limits the width to half the page.
  def review_panel_width_style
    width = cookies[:review_panel_width].to_s[/\A\d{1,4}\z/]
    "--review-panel-width: #{width}px" if width
  end

  def platform_filter_label(keys)
    return "Any platform" if keys.empty?
    return "#{keys.size} platforms" if keys.size > 2

    keys.map { |key| Project::PLATFORMS.fetch(key).sub(/ \(.*/, "") }.join(", ")
  end
end
