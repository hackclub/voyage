# frozen_string_literal: true

# What one reviewer sees waiting, filtered and ordered, for the web queue and the API.
class ReviewQueue
  SHIPS = %w[first reship].freeze
  SORTS = %w[oldest newest most_hours fewest_hours].freeze
  GROUPS = %w[type ship].freeze

  attr_reader :sort, :group, :type_filter, :platform_filter, :ship_filter, :query

  def initialize(reviewer, params)
    @reviewer = reviewer
    @sort = params[:sort].presence_in(SORTS)
    @group = params[:group].presence_in(GROUPS)
    @type_filter = params[:type].presence_in(Project.project_types.keys)
    @platform_filter = Array.wrap(params[:platform]).flat_map { it.to_s.split(",") } & Project::PLATFORMS.keys
    @ship_filter = params[:ship].presence_in(SHIPS)
    @query = params[:q].to_s.strip.presence
  end

  def filter(relation)
    relation = relation.where(project_type: type_filter) if type_filter
    relation = relation.where("projects.platforms && ARRAY[?]::varchar[]", platform_filter) if platform_filter.any?
    relation = relation.public_send(ship_filter == "reship" ? :reshipped : :first_shipped) if ship_filter
    relation = relation.matching("%#{Project.sanitize_sql_like(query)}%") if query
    relation
  end

  # With no sort chosen each list keeps its own order, under the grouping if any.
  def arrange(relation, after_group: nil)
    return relation unless sort || group || after_group

    orders = [ group_order, after_group, sort_order ].compact
    orders += relation.order_values unless sort
    relation.reorder(*orders, :id)
  end

  # The reviewer's own section, shown above the rest.
  def mine(filtered)
    waiting = filtered.awaiting_review
    # A tagged project someone else is reviewing stays in the queue, where its claim is shown.
    ids = waiting.where(id: Project.assigned_to(@reviewer).claimable_by(@reviewer).select(:id))
                 .or(waiting.where(claimed_by_id: @reviewer.id, claimed_until: Time.current..)).select(:id)
    # A flagged ship an admin tagged this reviewer on is theirs to decide like any other.
    filtered.where(id: ids).or(filtered.where(id: handed_over)).order(:shipped_at)
  end

  def others(filtered) = filtered.awaiting_review.where.not(id: mine(filtered).select(:id))

  # Waiting and handed over together, for totals.
  def all(filtered) = filtered.where(id: filtered.awaiting_review.select(:id)).or(filtered.where(id: handed_over))

  def claimed_last
    Arel.sql(Project.sanitize_sql_array([ "(projects.claimed_by_id IS NOT NULL AND projects.claimed_by_id <> ? " \
                                          "AND projects.claimed_until > ?) ASC", @reviewer.id, Time.current ]))
  end

  private

  def handed_over = Project.submitted.tagged_since_flag(@reviewer).select(:id)

  def group_order
    case group
    when "type" then Arel.sql("projects.project_type ASC NULLS LAST")
    when "ship" then Arel.sql("#{Project.reship_sql} ASC")
    end
  end

  def sort_order
    case sort
    when "oldest" then Arel.sql("projects.shipped_at ASC NULLS LAST")
    when "newest" then Arel.sql("projects.shipped_at DESC NULLS LAST")
    when "most_hours" then Arel.sql("#{Project::COUNTED_SECONDS_SQL} DESC")
    when "fewest_hours" then Arel.sql("#{Project::COUNTED_SECONDS_SQL} ASC")
    end
  end
end
