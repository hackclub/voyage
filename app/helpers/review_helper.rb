# frozen_string_literal: true

module ReviewHelper
  def platform_filter_label(keys)
    return "Any platform" if keys.empty?
    return "#{keys.size} platforms" if keys.size > 2

    keys.map { |key| Project::PLATFORMS.fetch(key).sub(/ \(.*/, "") }.join(", ")
  end
end
