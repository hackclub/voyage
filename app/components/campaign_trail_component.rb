# frozen_string_literal: true

class CampaignTrailComponent < Ui::BaseComponent
  include CampaignStepStates

  CROWD_SHOWN = 3

  # The overview's fragment cache digests only its own template, not the component's files.
  SOURCE_DIGEST = ActiveSupport::Digest.hexdigest(
    [ __FILE__, __FILE__.sub(/\.rb\z/, ".html.erb"), "app/components/concerns/campaign_step_states.rb",
      "app/components/ui/icon_component.rb" ].map { |path| File.read(Rails.root.join(path)) }.join
  )

  def initialize(campaign:, enrollment:, layout:, view_box:, here: nil, crowds: nil)
    @campaign = campaign
    @enrollment = enrollment
    @layout = layout
    @view_box = view_box.split.map(&:to_f)
    @here = here
    @crowds = crowds
  end

  # Everything the rendered HTML reads, so a change to any of it renders a new fragment.
  def cache_key
    parts = [
      SOURCE_DIGEST, campaign.id, campaign.updated_at,
      steps.map { |step| [ step.id, step.updated_at ] }, campaign.paths.map { |path| [ path.id, path.updated_at ] },
      @view_box, layout.points.to_a, layout.edges, here,
      (fork_tags.map { |tag| [ tag[:path].id, tag[:rewards] ] } if fork_tags?),
      (if enrollment
         current = current_step
         [ enrollment.id, enrollment.updated_at, enrollment.status, enrollment.campaign_path_id, done_ids.sort,
           current&.id, (progress_on(current) if current && counted?(current)) ]
       end),
      [ *steps.map(&:id), :finish ].map { |key| crowd_digest(crowd_on(key)) }
    ]
    [ "campaign-trail", ActiveSupport::Digest.hexdigest(parts.inspect) ]
  end

  private

  attr_reader :campaign, :enrollment, :layout, :here, :crowds

  def crowd_digest(crowd)
    [ crowd.count, crowd.users.select(&:profile_visible?).first(CROWD_SHOWN).map { |user| [ user.id, user.portrait_url ] } ]
  end

  def progress_data
    return {} unless enrollment

    done = done_ids.map(&:to_s) + (enrollment.completed? ? [ "finish" ] : [])
    { trail_enrollment_value: enrollment.id, trail_done_value: done.to_json, trail_here_value: here.to_s }
  end

  # Members standing at the fork are drawn on the last shared step, where their voyager waits.
  def crowd_on(key)
    return CampaignCrowds::EMPTY unless crowds
    return crowds.finished(campaign) if key == :finish

    crowd = crowds.on_step(step_by_id(key))
    return crowd unless campaign.forked? && campaign.steps_before_fork.last&.id == key

    fork = crowds.at_fork(campaign)
    CampaignCrowds::Crowd.new(users: crowd.users + fork.users, count: crowd.count + fork.count)
  end

  def crowd_tag(crowd)
    return unless crowd.any?

    faces = crowd.users.select(&:profile_visible?).first(CROWD_SHOWN)
    tag.span(class: "map-trail__crowd", aria: { hidden: true }) do
      safe_join(faces.map { |user| image_tag(user.portrait_url, alt: "", loading: "lazy") } +
                [ (tag.span("+#{crowd.count - faces.size}", class: "map-trail__crowd-more") if crowd.count > faces.size) ])
    end
  end

  def crowd_label(key, crowd)
    return "" unless crowd.any?

    n = crowd.count
    if key == :finish
      n == 1 ? ". 1 player finished" : ". #{n} players finished"
    else
      n == 1 ? ". 1 other player is here" : ". #{n} other players are here"
    end
  end

  def counted_progress(step, state)
    [ progress_on(step), step.requirement ] if state == :current && counted?(step)
  end

  def node_label(step, state)
    count = counted_progress(step, state)
    "#{label(step)}#{". #{count[0]} of #{count[1]} done" if count}#{crowd_label(step.id, crowd_on(step.id))}"
  end

  def fork_tags?
    campaign.forked? && enrollment&.path.nil? && !enrollment&.completed?
  end

  # Each path's tag sits above its first step.
  def fork_tags
    campaign.paths.filter_map do |path|
      steps = campaign.steps_on(path)
      head = steps.first
      next unless head && layout.points.key?(head.id)

      { path: path, point: point_of(head.id), rewards: path_rewards(steps) }
    end
  end

  def path_rewards(steps)
    coins = steps.sum(&:coins)
    gems = steps.sum(&:gems)
    list = []
    list << "+#{coins} coins" if coins.positive?
    list << "+#{pluralize(gems, 'gem')}" if gems.positive?
    list + steps.flat_map(&:prize_names)
  end

  def here_class(key) = key == here ? "map-trail__node--here" : nil

  def steps = @steps ||= campaign.steps.select { |step| layout.points.key?(step.id) }

  def point_of(key) = layout.points.fetch(key)

  def finish_point = point_of(:finish)

  # A path's steps are numbered along that path's route; shared steps along the member's own route. Prize steps aren't numbered.
  def number(step)
    route = step.path ? campaign.route(step.path) : (@route ||= campaign.route_for(enrollment))
    route.reject(&:prize?).index(step).to_i + 1
  end

  def label(step)
    name = step.prize? ? "Prize" : "Step #{number(step)}"
    "#{name}: #{step.descriptor}#{", on #{step.path.name}" if step.path}"
  end

  def mark(step, state)
    return render(Ui::IconComponent.new(:chest)) if step.prize?
    return render(Ui::IconComponent.new(:check)) if state == :done

    kind_icon(step)
  end

  def percent(point)
    vx, vy, vw, vh = @view_box
    [ ((point[0] - vx) / vw * 100).round(2), ((point[1] - vy) / vh * 100).round(2) ]
  end

  def position_style(point)
    x, y = percent(point)
    "left: #{x}%; top: #{y}%;"
  end

  def line_attrs(from, to)
    (x1, y1), (x2, y2) = percent(point_of(from)), percent(point_of(to))
    { x1: x1, y1: y1, x2: x2, y2: y2 }.merge(path_attrs(edge_path(from, to))).deep_merge(data: { trail_target: "path", from: from, to: to })
  end

  def arrow_style(from, to)
    (x1, y1), (x2, y2) = percent(point_of(from)), percent(point_of(to))
    "left: #{((x1 + x2) / 2).round(2)}%; top: #{((y1 + y2) / 2).round(2)}%;"
  end

  # The trail draws one path at a time: the member's own, or the one selected in the region panel.
  def shown_path = enrollment&.path || campaign.paths.first

  def path_attrs(path)
    return {} unless path

    { data: { path_id: path.id }, hidden: path != shown_path }
  end

  def edge_path(from, to)
    [ from, to ].filter_map { |key| step_by_id(key).path unless key == :finish }.first
  end

  def path_class(path) = ("map-trail__tone--#{path_tone(path)}" if path && fork_tags?)

  def step_by_id(id) = (@by_id ||= steps.index_by(&:id)).fetch(id)
end
