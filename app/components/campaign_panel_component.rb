# frozen_string_literal: true

class CampaignPanelComponent < Ui::BaseComponent
  include CampaignStepStates

  Stop = Data.define(:index, :kind, :step, :state, :number, :label)
  Speaker = Data.define(:name, :portrait, :tone)
  Scene = Data.define(:index, :speaker, :line)
  Visual = Data.define(:name, :src, :tag, :about, :avatar) do
    def initialize(name:, src: nil, tag: nil, about: nil, avatar: nil) = super
  end

  PROJECT_STEPS = %w[ship_project write_devlogs].freeze

  ACTIONS = {
    "ship_project" => [ "Open projects", :projects_path ],
    "write_devlogs" => [ "Open projects", :projects_path ],
    "comment_on_project" => [ "Open feed", :feed_path ],
    "comment_on_profile" => [ "Open feed", :feed_path ],
    "follow_user" => [ "Open feed", :feed_path ],
    "follow_project" => [ "Open feed", :feed_path ],
    "mutual_follow" => [ "Open feed", :feed_path ],
    "leave_guestbook_sticker" => [ "Open feed", :feed_path ],
    "circuit_streak" => [ "Open circuit", :circuit_path ],
    "like_devlog" => [ "Open feed", :feed_path ],
    "save_shop_item" => [ "Open shop", :shop_path ],
    "catch_fish" => [ "Open map", :overview_path ],
    "play_arcade_game" => [ "Open Fairgrounds", :map_region_path, "arcade" ],
    "beat_arcade_game" => [ "Open Fairgrounds", :map_region_path, "arcade" ],
    "reach_arcade_target" => [ "Open Fairgrounds", :map_region_path, "arcade" ]
  }.freeze

  FINISH_STATUS = { ahead: "Finish to earn", held: "Awaiting fraud check", review: "Reward on hold",
                    claimed: "Earned", declined: "Declined" }.freeze
  HOLD_HINTS = { held: "You'll get this once the fraud check passes on your ships.",
                 review: "An admin is reviewing it. You'll get a message once it's done." }.freeze

  SWITCH_CONFIRMATION = "Switch to %{path}? You can't switch paths again once you finish any step on one."

  PATH_TONES = %w[sky grape green gold].freeze

  def self.status_badge(enrollment)
    return [ "Completed", :green ] if enrollment&.completed?
    return [ "Paused", :neutral ] if enrollment&.parked?

    [ "Choose a path", :grape ] if enrollment&.active? && enrollment.at_fork?
  end

  def self.introducing?(enrollment) = enrollment.nil? || enrollment.parked?

  def initialize(campaign:, enrollment:, active_enrollment:, crowds:)
    @campaign = campaign
    @enrollment = enrollment
    @active_enrollment = active_enrollment
    @crowds = crowds
  end

  private

  attr_reader :campaign, :enrollment, :active_enrollment, :crowds

  def introducing? = self.class.introducing?(enrollment)

  def active? = enrollment&.active?

  def completed? = enrollment&.completed?

  def at_fork? = active? && enrollment.at_fork?

  def steering? = active? && enrollment.path.present? && !enrollment.path_locked?

  def other_paths = campaign.paths.reject { |path| path == enrollment.path }

  def finishers = crowds.finished(campaign)

  def choosers = crowds.at_fork(campaign)

  def users_on(step) = crowds.on_step(step)

  def elsewhere
    active_enrollment if active_enrollment && active_enrollment.campaign_id != campaign.id
  end

  def switch_confirmation
    return unless elsewhere

    from = elsewhere.campaign.title
    "Heads up! You're switching campaigns from #{from} to #{campaign.title}. Your progress on #{from} will be saved, " \
      "and any projects shipped for #{from} will count toward #{from}'s progress. You can return to it anytime."
  end

  def pause_confirmation
    "Your progress on #{campaign.title} will be saved, and any projects you've already shipped for " \
      "#{campaign.title} will still count toward it. While you don't have an active campaign, nothing you do " \
      "will count toward one."
  end

  def bonus_summary
    parts = []
    parts << pluralize(campaign.gem_reward, "gem") if campaign.gem_reward.positive?
    parts << "the #{campaign.badge_name} badge" if campaign.badge_name.present?
    parts.to_sentence
  end

  # Until a path is chosen the fork is one stop, numbered as long as the longest path.
  def stops
    @stops ||= begin
      number = 0
      stop = ->(step) do
        Stop.new(index: step.id.to_s, kind: step.prize? ? :prize : :step, step: step, state: state_of(step),
                 number: (number += 1 unless step.prize?), label: step.descriptor)
      end

      list = campaign.steps_before_fork.map(&stop)
      if campaign.forked?
        if enrollment&.path
          list.concat(campaign.steps_on(enrollment.path).map(&stop))
        else
          state = at_fork? ? :current : :ahead
          list << Stop.new(index: "fork", kind: :fork, step: nil, state: state, number: nil, label: "Pick a path")
          number += campaign.paths.map { |path| campaign.steps_on(path).count { |step| !step.prize? } }.max.to_i
        end
      end
      list.concat(campaign.steps_after_fork.map(&stop))
      @step_total = number
      list << Stop.new(index: "finish", kind: :finish, step: nil, state: completed? ? :done : :ahead, number: nil,
                       label: campaign.reward_item&.name || "Finish")
    end
  end

  def step_total
    stops
    @step_total
  end

  def caption
    return nil if completed? || introducing?

    now = stops.find { |stop| stop.state == :current }
    return nil unless now

    number = now.number || stops.take_while { |stop| stop != now }.filter_map(&:number).last.to_i + 1
    [ "Step #{number} of #{step_total}", enrollment.path&.name ].compact.join(" · ")
  end

  def stop_classes(stop)
    [ "campaign-route__stop", "campaign-route__stop--#{stop.state.to_s.dasherize}",
      ("campaign-route__stop--#{stop.kind}" unless stop.kind == :step) ].compact.join(" ")
  end

  def stop_mark(stop)
    return icon(:star) if stop.kind == :finish
    return icon(:fork) if stop.kind == :fork
    return icon(:chest) if stop.kind == :prize
    return icon(:check) if stop.state == :done

    stop.number
  end

  def stop_label(stop)
    stop.number ? "Step #{stop.number}, #{stop.state}: #{stop.label}" : "#{stop.label}, #{stop.state}"
  end

  def icon(name) = render(Ui::IconComponent.new(name))

  def region_art = campaign.region&.dig("art", "href")

  def campaign_speaker
    @campaign_speaker ||= Speaker.new(name: campaign.npc_name, portrait: portrait_of(campaign), tone: "grape")
  end

  def speaker_for(step)
    path = campaign.paths.find { |candidate| candidate.id == step&.campaign_path_id }
    return campaign_speaker unless path

    Speaker.new(name: path.npc_name.presence || campaign_speaker.name,
                portrait: portrait_of(path) || campaign_speaker.portrait, tone: path_tone(path))
  end

  def path_tone(path) = PATH_TONES[campaign.paths.index(path).to_i % PATH_TONES.size]

  def portrait_of(record)
    @portraits ||= {}
    @portraits.fetch(record) do
      @portraits[record] = if record.npc_portrait.attached?
        helpers.url_for(record.attachment_for_display(:npc_portrait, { resize_to_fill: [ 160, 160 ] }))
      end
    end
  end

  def completions
    @completions ||= enrollment ? enrollment.step_completions.includes(campaign_step: :prize_item).order(:created_at, :id).to_a : []
  end

  def completion_for(step) = completions.find { |c| c.campaign_step_id == step.id }

  def latest_lore_step
    return @latest_lore_step if defined?(@latest_lore_step)

    @latest_lore_step = completions.reverse_each.map(&:campaign_step).find { |step| step.lore_after.present? }
  end

  def title_shown? = !campaign.title.to_s.strip.casecmp?(campaign.region_name)

  def main_scene
    return @main_scene if defined?(@main_scene)

    speaker, line = if completed? && campaign.lore_finish.present?
      [ campaign_speaker, campaign.lore_finish ]
    elsif !introducing? && latest_lore_step
      [ speaker_for(latest_lore_step), latest_lore_step.lore_after ]
    else
      [ campaign_speaker, campaign.lore ]
    end
    @main_scene = (Scene.new(index: "main", speaker: speaker, line: line) if line.present?)
  end

  # Keyed on the text too, so an edited line types again.
  def line_key(scene) = "#{campaign.id}:#{Digest::MD5.hexdigest(scene.line)[0, 10]}"

  def extra_scenes
    replays = stops.select { |stop| stop.step && stop.state == :done && stop.step.lore_after.present? }
                   .map { |stop| Scene.new(index: stop.index, speaker: speaker_for(stop.step), line: stop.step.lore_after) }
    previews = if at_fork?
      campaign.paths.select { |path| path.description.present? }.map do |path|
        first = campaign.steps_on(path).first
        Scene.new(index: "path-#{path.id}", speaker: first ? speaker_for(first) : campaign_speaker, line: path.description)
      end
    end
    replays + previews.to_a
  end

  def card_stops = stops.reject { |stop| stop.kind == :finish || (active? && stop.state == :current) }

  # The fork's card also answers for every path step, so a trail node on an unchosen path opens it.
  def view_index(stop)
    return stop.index unless stop.kind == :fork

    [ "fork", *campaign.paths.flat_map { |path| campaign.steps_on(path).map(&:id) } ].join(" ")
  end

  def prize_visuals(step)
    list = []
    list << item_visual(step.prize_item) if step.prize_item
    if (entry = step.prize_entry)
      src = Stickers.special.find { |s| s.key == entry.key }&.url if entry.sticker?
      list << Visual.new(name: entry.name, src: src, tag: entry.tag, about: entry.about, avatar: entry.avatar_parts)
    end
    list << Visual.new(name: "#{step.coins} coins") if step.coins.positive?
    list << Visual.new(name: pluralize(step.gems, "gem"), about: "A premium shop currency.") if step.gems.positive?
    list
  end

  def item_visual(item)
    Visual.new(name: item.name, src: item.picture, tag: CampaignPrize::PHYSICAL_TAG, about: item.description.presence)
  end

  def path_tasks(path) = campaign.steps_on(path).reject(&:prize?)

  def path_prizes(path)
    steps = campaign.steps_on(path)
    steps.select(&:prize?).flat_map { |step| prize_visuals(step) } +
      steps.reject(&:prize?).flat_map { |step| step.prize_names.map { |name| Visual.new(name: name) } }
  end

  def done_on(step)
    completion_for(step)&.created_at&.in_time_zone(helpers.current_user&.time_zone_or_default || "UTC")
  end

  def step_actions
    @step_actions ||= (enrollment ? enrollment.step_actions.includes(:subject).to_a : []).tap do |actions|
      devlogs = actions.map(&:subject).grep(Devlog)
      ActiveRecord::Associations::Preloader.new(records: devlogs, associations: :project).call if devlogs.any?
    end
  end

  def action_subjects(step)
    step_actions.select { |action| action.campaign_step_id == step.id }.filter_map do |action|
      case action.subject
      when Project then action.subject.title
      when HourReview then action.subject.project&.title
      when User then ("@#{action.subject.username}" if action.subject.username.present?)
      when Devlog then action.subject.project&.then { "a devlog on #{it.title}" }
      when ShopItem then action.subject.name
      when FishCatch then action.subject.fish&.name
      end
    end.uniq
  end

  def step_detail(step, state)
    count = if counted?(step)
      state == :ahead ? "#{step.requirement} needed" : "#{progress_on(step)} of #{step.requirement}"
    end
    size = "#{step.min_members}+ people" if step.circuit_streak?
    size = "#{step.min_hours}h+ each" if step.min_hours
    size = helpers.arcade_step_detail(step) if step.arcade?
    hint = kind_hint(step) unless (state == :current && counted?(step)) || step.reach_arcade_target?
    [ hint, size, count ].compact.join(", ")
  end

  def rewards(step)
    return [] if step.prize?

    list = []
    list << [ "+#{step.coins} coins", :gold ] if step.coins.positive?
    list << [ "+#{pluralize(step.gems, 'gem')}", :grape ] if step.gems.positive?
    step.prize_names.each { |name| list << [ name, :sky ] }
    list
  end

  def action_for(step)
    return profile_action if step.comment_on_profile? && profile_action
    return [ "New project", helpers.new_project_path ] if step.kind.in?(PROJECT_STEPS) && needs_first_project?

    label, route, *args = ACTIONS[step.kind]
    [ label, helpers.public_send(route, *args) ] if label
  end

  # The step only counts a comment on someone else's profile, and the feed has no profile comments.
  def profile_action
    return @profile_action if defined?(@profile_action)

    counted = step_actions.select(&:comment_on_profile?).map(&:subject_id)
    username = User.publicly_visible.where.not(id: [ helpers.current_user&.id, *counted ])
                   .order(Arel.sql("RANDOM()")).pick(:username)
    @profile_action = ([ "Open member profile", helpers.profile_path(username) ] if username)
  end

  def needs_first_project?
    return @needs_first_project if defined?(@needs_first_project)

    user = helpers.current_user
    @needs_first_project = user.present? && user.can_start_projects? && !helpers.settings.submissions_locked? &&
                           !user.projects.real.exists?
  end

  def prize_status(step)
    completion = completion_for(step)
    return nil unless completion && step.prize_item_id

    { pending: "Ready to claim", claimed: "Claimed", declined: "Declined" }.fetch(completion.reward_state)
  end

  def pending_prizes = completions.select(&:reward_pending?)

  def address_missing? = !helpers.current_user&.address_on_file?

  def finish_state
    return :review if enrollment&.completed? && enrollment.reward_in_review?
    return :held if enrollment&.reward_held?
    return :pending if enrollment&.reward_pending?
    return :claimed if enrollment&.reward_order
    return :declined if enrollment&.completed?

    :ahead
  end
end
