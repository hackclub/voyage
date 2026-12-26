# frozen_string_literal: true

# The top 10s are shared by everyone and cached; a member's own row is worked out per request.
class Leaderboard
  SIZE = 10
  TTL = 5.minutes
  BOARDS = { "streaks" => "Streaks", "xp" => "XP", "circuits" => "Circuits" }.freeze

  Row = Data.define(:rank, :id, :name, :score, :detail, :people)
  Person = Data.define(:id, :username, :portrait)

  def self.expire = BOARDS.each_key { |board| Rails.cache.delete(cache_key(board)) }

  def self.cache_key(board) = "leaderboards/#{board}"

  def initialize(user)
    @user = user
  end

  def top(board)
    Rails.cache.fetch(self.class.cache_key(board), expires_in: TTL) { send(:"top_#{board}") }
  end

  def mine(board)
    top(board).any? { |row| row.id == own_id(board) } ? nil : send(:"my_#{board}")
  end

  def mine?(board, row) = row.id == own_id(board)

  def hidden?(board) = board != "circuits" && @user.hidden_from_leaderboards?

  private

  def own_id(board) = board == "circuits" ? circuit&.id : @user.id

  def circuit
    return @circuit if defined?(@circuit)

    @circuit = @user.circuit
  end

  def streakers = User.on_leaderboards.where("streak_days > 0")

  def top_streaks
    users = streakers.with_attached_avatar.order(streak_days: :desc, longest_streak_days: :desc, id: :asc).limit(SIZE)
    users.map.with_index(1) { |user, rank| streak_row(user, rank) }
  end

  def my_streaks
    return unless @user.profile_visible? && @user.streak_days.positive?

    ahead = streakers.where("(streak_days, longest_streak_days, -users.id) > (?, ?, ?)",
                            @user.streak_days, @user.longest_streak_days, -@user.id)
    streak_row(@user, ahead.count + 1)
  end

  def streak_row(user, rank)
    member_row(user, rank, score: "#{user.streak_days} #{"day".pluralize(user.streak_days)}",
                           detail: "Longest #{user.longest_streak_days}")
  end

  def xp_totals
    LedgerEntry.joins(:user).merge(User.on_leaderboards).group(:user_id).having("SUM(ledger_entries.xp) > 0")
  end

  def top_xp
    totals = xp_totals.order(Arel.sql("SUM(ledger_entries.xp) DESC, ledger_entries.user_id ASC")).limit(SIZE)
                      .pluck(:user_id, Arel.sql("SUM(ledger_entries.xp)"))
    users = User.with_attached_avatar.where(id: totals.map(&:first)).index_by(&:id)
    totals.map.with_index(1) { |(id, xp), rank| xp_row(users.fetch(id), rank, xp) }
  end

  def my_xp
    xp = @user.xp
    return unless @user.profile_visible? && xp.positive?

    ahead = xp_totals.having("(SUM(ledger_entries.xp), -ledger_entries.user_id) > (?, ?)", xp, -@user.id)
    xp_row(@user, LedgerEntry.from(ahead.select(:user_id), :ahead).count + 1, xp)
  end

  def xp_row(user, rank, xp)
    member_row(user, rank, score: "#{xp.to_fs(:delimited)} XP", detail: "Level #{Keep.level_for(xp)}")
  end

  def member_row(user, rank, score:, detail:)
    Row.new(rank: rank, id: user.id, name: user.display_name, score: score, detail: detail, people: [ person(user) ])
  end

  def circuits
    in_good_standing = CircuitMembership.active.joins(:user).merge(User.in_good_standing)
    big_enough = in_good_standing.group(:circuit_id).having("COUNT(*) >= ?", Circuit::MIN_SIZE)
    Circuit.active.where("current_streak > 0 OR #{Circuit::BLUE_WEEKS_SQL} > 0")
           .where(id: big_enough.select(:circuit_id))
           .where(id: in_good_standing.where.not(users: { role: :super_admin }).select(:circuit_id))
  end

  def top_circuits
    listed = circuits.with_blue_weeks.by_streak.limit(SIZE).to_a
    people = circuit_people(listed)
    listed.map.with_index(1) { |circuit, rank| circuit_row(circuit, rank, people) }
  end

  def my_circuits
    own = circuits.with_blue_weeks.find_by(id: circuit&.id)
    return unless own

    ahead = circuits.where(<<~SQL.squish, own.current_streak, own.blue_weeks, own.best_streak, own.completed_weeks_count, -own.id)
      (current_streak, #{Circuit::BLUE_WEEKS_SQL}, best_streak, completed_weeks_count, -circuits.id) > (?, ?, ?, ?, ?)
    SQL
    circuit_row(own, ahead.count + 1, circuit_people([ own ]))
  end

  def circuit_people(circuits)
    memberships = CircuitMembership.active.where(circuit: circuits).order(:joined_at)
                                   .joins(:user).merge(User.on_leaderboards)
                                   .includes(user: { avatar_attachment: :blob })
    memberships.group_by(&:circuit_id).transform_values { |rows| rows.map { |membership| person(membership.user) } }
  end

  def circuit_row(circuit, rank, people)
    gold, blue = circuit.current_streak, circuit.blue_weeks
    Row.new(rank: rank, id: circuit.id, name: circuit.name, people: people.fetch(circuit.id, []),
            score: gold.positive? ? "#{gold} gold #{"week".pluralize(gold)}" : "#{blue} blue #{"week".pluralize(blue)}",
            detail: ("+#{blue} blue" if gold.positive? && blue.positive?))
  end

  def person(user) = Person.new(id: user.id, username: user.username, portrait: user.portrait_url)
end
