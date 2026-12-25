# frozen_string_literal: true

module CampaignStepStates
  KIND_ICONS = { "ship_project" => :sailboat, "write_devlogs" => :quill, "comment_on_profile" => :bottle,
                 "comment_on_project" => :bottle, "follow_user" => :spyglass, "follow_project" => :compass,
                 "mutual_follow" => :arrow_path, "leave_guestbook_sticker" => :star, "find_rainbow_pot" => :sun,
                 "circuit_streak" => :circuit, "like_devlog" => :heart, "save_shop_item" => :shopping_bag,
                 "catch_fish" => :map_pin, "play_arcade_game" => :ticket, "beat_arcade_game" => :trophy,
                 "reach_arcade_target" => :flag }.freeze

  PATH_TONES = %w[sky grape green gold].freeze

  def path_tone(path) = PATH_TONES[campaign.paths.index(path).to_i % PATH_TONES.size]

  def kind_icon(step) = render(Ui::IconComponent.new(KIND_ICONS.fetch(step.kind, :map_pin)))

  def state_of(step)
    return :done if done_ids.include?(step.id)
    return :current if current_step&.id == step.id
    return :off_path if off_path?(step)

    :ahead
  end

  def current_step
    return nil unless enrollment && !enrollment.completed?

    @current_step ||= enrollment.current_step
  end

  def done_ids
    @done_ids ||= enrollment ? enrollment.step_completions.pluck(:campaign_step_id).to_set : Set.new
  end

  # A step on a path the member didn't take.
  def off_path?(step)
    enrollment&.campaign_path_id.present? && step.campaign_path_id.present? &&
      step.campaign_path_id != enrollment.campaign_path_id
  end

  def progress_on(step)
    return 0 unless enrollment

    (@progress ||= {})[step.id] ||= enrollment.progress_on(step)
  end

  def counted?(step) = step.requirement > 1

  def kind_hint(step)
    step.kind_label unless step.kind_label.casecmp?(step.descriptor.strip)
  end
end
