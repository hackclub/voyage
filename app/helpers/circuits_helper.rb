# frozen_string_literal: true

module CircuitsHelper
  WEEK_STATES = {
    "open" => [ "In progress", :neutral ],
    "pending" => [ "Waiting on reviews", :sky ],
    "completed" => [ "Completed", :green ],
    "missed" => [ "Missed", :red ]
  }.freeze

  MEMBER_STATES = {
    gold: [ "Gold", :gold ], blue: [ "Blue", :sky ], grey: [ "Not yet", :neutral ], left: [ "Left", :neutral ]
  }.freeze

  def circuit_hours_line(member, threshold_hours)
    return "#{member.approved_hours}h approved" if member.gold?

    "#{member.logged_hours}h of #{threshold_hours}h"
  end

  def circuit_tier_hours(seconds) = format("%gh", floored_hours(seconds))

  def circuit_member_badge(member)
    label, tone = MEMBER_STATES.fetch(member.state)
    render Ui::BadgeComponent.new(label, tone: tone)
  end

  def circuit_week_badge(week)
    label, tone = WEEK_STATES.fetch(week.status)
    render Ui::BadgeComponent.new(label, tone: tone)
  end

  def circuit_member_dots(week)
    dots = week.members.sort_by(&:id).map do |member|
      tag.span(class: "circuit-ring__dot circuit-ring__dot--#{member.state}",
               title: "#{member.user.display_name}: #{member.state == :left ? 'left' : member.state}")
    end
    tag.span(safe_join(dots), class: "circuit-ring__dots", aria: { hidden: true })
  end

  def circuit_short_members(week) = week.members.select { |member| member.state == :grey }.sort_by(&:id)

  def circuit_members_sentence(week)
    week.members.sort_by(&:id).map do |member|
      "#{member.user.display_name} #{member.state == :left ? 'left' : member.state}"
    end.to_sentence
  end
end
