# frozen_string_literal: true

module ShipActivityHelper
  PROBLEMS = {
    no_links: "No Hackatime projects are linked.",
    not_connected: "The member's Hackatime account isn't connected.",
    hackatime_refused: "Hackatime refused the member's connection. They need to reconnect it.",
    hackatime_down: "Couldn't reach Hackatime. Reload the page to retry.",
    not_github: "The repository isn't on GitHub, so its commits can't be listed.",
    repo_missing: "GitHub can't find this repository. It may be private.",
    github_down: "Couldn't load commits from GitHub. Reload the page to retry."
  }.freeze

  LONG_COMMIT_SECONDS = 3.hours.to_i

  HEATMAP_SLOT_HOURS = 3

  # 0 for none, then up to 30 minutes, 1 hour, 2 hours, and more.
  def heatmap_level(seconds)
    return 0 if seconds < 1

    [ 30.minutes, 1.hour, 2.hours ].count { |limit| seconds > limit } + 1
  end

  def ship_activity_problem(problem) = PROBLEMS.fetch(problem)

  def commit_seconds_tag(seconds)
    long = seconds >= LONG_COMMIT_SECONDS
    tag.span(hours_words(seconds), class: [ "tally w-16 shrink-0", long ? "font-semibold text-gold-700" : "text-ink-700" ])
  end
end
