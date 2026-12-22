# frozen_string_literal: true

class NextStep
  include Rails.application.routes.url_helpers

  Step = Data.define(:kind, :label, :href, :http_method, :body, :subject) do
    def initialize(kind:, label:, href:, http_method: nil, body: nil, subject: nil) = super
  end

  RULES = %i[
    approved_review rejected_review streak_at_risk devlog_due
    tutorial tutorial_stickers campaign first_project connect_hackatime
    rejected draft aged_out in_review
    fishing new_project
  ].freeze

  def initialize(user)
    @user = user
  end

  def first(kinds)
    unknown = kinds - RULES
    raise ArgumentError, "unknown next-step kinds: #{unknown.join(', ')}" if unknown.any?

    RULES.each do |kind|
      next unless kind.in?(kinds)

      step = send(kind)
      return step if step
    end
    nil
  end

  def projects = @projects ||= user.projects.kept.real.newest_first.to_a

  private

  attr_reader :user

  def approved_review
    note = unread_review("approved")
    Step.new(kind: :approved_review, label: "Open project", href: nil, subject: note) if note
  end

  def rejected_review
    note = unread_review("rejected")
    Step.new(kind: :rejected_review, label: "Open project", href: note.path, subject: note.subject) if note
  end

  def unread_review(verdict)
    @unread_reviews ||= user.notifications.unread.review.newest_first.includes(:subject).select(&:showable?)
    @unread_reviews.find { |n| n.payload["verdict"] == verdict }
  end

  def streak_at_risk
    return if user.streak_days.zero? || user.activity_days.exists?(on: user.today)

    Step.new(kind: :streak_at_risk, label: "Go to projects", href: projects_path, subject: user.streak_days)
  end

  def devlog_due
    project, seconds = projects.select(&:devloggable?)
                               .map { |p| [ p, Devlog.seconds_since_last(p) ] }
                               .select { |p, _| Devlog.payout(p).max? }
                               .max_by(&:last)
    return unless project

    Step.new(kind: :devlog_due, label: "Write devlog", href: project_path(project, anchor: "devlog"),
             subject: [ project, seconds ])
  end

  def tutorial
    return unless user.can_start_projects?

    project = user.tutorial_project
    if project.nil?
      return unless user.needs_tutorial_project?

      Step.new(kind: :tutorial, label: "Start the tutorial", href: new_project_path,
               body: "Finish the two-minute tutorial to earn your first coins for tutorial stickers.")
    elsif project.draft?
      Step.new(kind: :tutorial, label: "Finish the tutorial", href: project_path(project),
               body: "Your practice project is ready. Press Ship to finish the tutorial.")
    end
  end

  def tutorial_stickers
    return unless user.tutorial_reward_available? && ShopItem.listed.exists?(tutorial_reward: true)

    Step.new(kind: :tutorial_stickers, label: "Go to shop", href: shop_path,
             body: "Your tutorial stickers are waiting for you in the shop.")
  end

  def first_project
    return if projects.any? || !user.can_start_projects?

    body = "Your tutorial stickers are on the way! Next step: start a new project." if user.tutorial_reward_claimed?
    Step.new(kind: :first_project, label: "New project", href: new_project_path, body:)
  end

  def connect_hackatime
    return if user.hackatime_connected? || !user.can_start_projects?

    Step.new(kind: :connect_hackatime, label: "Connect Hackatime", http_method: :post,
             href: auth_request_path(provider: "hackatime", back: 1),
             body: "Connect Hackatime so the time you spend coding counts.")
  end

  def rejected
    project = projects.find { |p| p.rejected? && !p.permanently_rejected? }
    return unless project

    Step.new(kind: :rejected, label: "Open project", href: project_path(project), subject: project,
             body: "#{project.title} was rejected. Fix it and ship it again.")
  end

  def draft
    project = projects.find(&:draft?)
    return unless project

    body = Devlog.open_for?(project) ? "#{project.title} is still a draft! You can still post a devlog :)" : "#{project.title} is still a draft."
    Step.new(kind: :draft, label: "Open project", href: project_path(project), subject: project, body:)
  end

  def aged_out
    return if user.can_start_projects?

    Step.new(kind: :aged_out, label: "Your inventory", href: inventory_path,
             body: "You can't start new projects because you're over 18. You can finish what you started and spend your coins.")
  end

  def in_review
    submitted = projects.select(&:submitted?)
    return if submitted.empty?

    position = submitted.first.review_queue_position
    body = "#{submitted.size} #{'project'.pluralize(submitted.size)} in review."
    body += " The newest one is #{position.ordinalize} in queue." if position
    Step.new(kind: :in_review, label: "New project", href: new_project_path, subject: submitted.first, body:)
  end

  def campaign
    return if !user.can_earn? || user.campaign_enrollments.active.exists?

    started = user.campaign_enrollments.pluck(:campaign_id)
    campaign = Campaign.unlocked_for(user).find { |open| started.exclude?(open.id) }
    return unless campaign

    Step.new(kind: :campaign, label: "See #{campaign.region_name}", href: map_region_path(campaign.region_id),
             subject: campaign)
  end

  def fishing
    Step.new(kind: :fishing, label: "Go fishing", href: map_region_path("fishing"))
  end

  def new_project
    Step.new(kind: :new_project, label: "New project", href: new_project_path)
  end
end
