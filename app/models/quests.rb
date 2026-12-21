# frozen_string_literal: true

module Quests
  Task = Data.define(:key, :name, :line, :glyph, :coins, :xp, :target, :done, :at,
                     :route, :internal, :airtable_field, :awaiting_check, :available) do
    def initialize(line: nil, coins: 0, xp: 0, route: nil, internal: false, airtable_field: nil, at: nil,
                   awaiting_check: nil, available: nil, **) = super

    def available_to?(user) = available.nil? || available.call(user)

    def link? = route.present?

    def internal? = internal

    def synced? = airtable_field.present?
  end

  # Both return user id => time for many users in one query, for the Airtable sync.
  def self.first_entry_at(kind)
    ->(user_ids) { LedgerEntry.where(user_id: user_ids, kind: kind).group(:user_id).minimum(:created_at) }
  end

  def self.first_project_at
    ->(user_ids) { Project.real.where(user_id: user_ids).group(:user_id).minimum(:created_at) }
  end

  CATALOGUE = [
    Task.new(
      key: "ship_one", name: "Ship something",
      line: "Create a project and ship it!",
      glyph: "⚑", xp: 5, target: 1,
      airtable_field: "voyageShippedFirstProject",
      done: ->(user) { LedgerEntry.where(user: user, kind: :shipped).count },
      at: first_entry_at(:shipped)
    ),
    Task.new(
      key: "devlog_one", name: "Write a devlog",
      line: "Write a devlog, ship it, get it paid out.",
      glyph: "✎", xp: 3, target: 1,
      airtable_field: "voyageWroteDevlog",
      done: ->(user) { LedgerEntry.where(user: user, kind: :devlogged).count },
      at: first_entry_at(:devlogged),
      awaiting_check: ->(user) { user.devlogs.approved.where(project_id: user.projects.real.awaiting_release.select(:id)).exists? }
    ),
    Task.new(
      key: "draft_two", name: "Start a second project",
      line: "Have two projects created at once.",
      glyph: "☰", xp: 3, target: 2,
      done: ->(user) { user.projects.real.count }
    ),
    Task.new(
      key: "ship_three", name: "Ship three projects",
      glyph: "⚔", xp: 12, target: 3,
      done: ->(user) { LedgerEntry.where(user: user, kind: :shipped).count }
    ),
    Task.new(
      key: "revise_one", name: "Reship a rejected project",
      line: "Fix a rejected project and ship it again.",
      glyph: "⟲", xp: 5, target: 1,
      airtable_field: "voyageReshipped",
      done: ->(user) { LedgerEntry.where(user: user, kind: :reshipped).count },
      at: first_entry_at(:reshipped),
      available: ->(user) { user.projects.real.rejected.exists? || LedgerEntry.where(user: user, kind: :reshipped).exists? }
    )
  ].freeze

  FIRST_PROJECT = Task.new(
    key: "first_project", name: "Make your first project",
    glyph: "✦", coins: LedgerEntry::COIN_VALUES.fetch("first_project_created"), target: 1,
    airtable_field: "voyageFirstProject",
    done: ->(user) { user.projects.real.count },
    at: first_project_at, route: :projects_path
  )

  # Finishing the walkthrough is what finishes onboarding — same act.
  COMPLETE_TUTORIAL = Task.new(
    key: "complete_tutorial", name: "Complete the tutorial",
    line: "Complete the tutorial with Cecil.",
    glyph: "◈", coins: LedgerEntry::COIN_VALUES.fetch("onboarding_completed"), target: 1,
    airtable_field: "voyageOnboardingCompleted",
    done: ->(user) { LedgerEntry.where(user: user, kind: :onboarding_completed).count },
    at: first_entry_at(:onboarding_completed)
  )

  CONNECT_HACKATIME = Task.new(
    key: "connect_hackatime", name: "Connect Hackatime",
    line: "Link your account so your coding hours get counted.",
    glyph: "⌛", xp: 3, target: 1,
    done: ->(user) { user.hackatime_connected? ? 1 : 0 },
    route: :profile_settings_path
  )

  # Kept out of CATALOGUE: `rotation` divides by its length, so mixing internal quests in would reshuffle every existing board.
  INTERNAL = [
    Task.new(
      key: "first_approval", name: "First approval",
      line: "A reviewer signed off their first submission.",
      glyph: "✔", coins: 0, target: 1, internal: true,
      airtable_field: "voyageFirstApproval",
      done: ->(user) { LedgerEntry.where(user: user, kind: :approved).count },
      at: first_entry_at(:approved)
    )
  ].freeze

  BY_KEY = CATALOGUE.index_by(&:key)
                    .merge(INTERNAL.index_by(&:key))
                    .merge(FIRST_PROJECT.key => FIRST_PROJECT,
                           COMPLETE_TUTORIAL.key => COMPLETE_TUTORIAL,
                           CONNECT_HACKATIME.key => CONNECT_HACKATIME).freeze

  # Paid whether or not the quest is on the member's board when it's finished.
  XP_TASKS = [ *CATALOGUE, CONNECT_HACKATIME ].freeze

  # Safe to call repeatedly: one completion row per quest, and the ledger dedups on that row.
  def self.settle!(user)
    return unless user.can_earn?
    return if Setting.current.program_over?(user.today)

    paid = QuestCompletion.where(user: user).pluck(:quest_key).to_set
    XP_TASKS.each do |task|
      next if paid.include?(task.key) || !Standing.new(task, user).complete?

      completion = QuestCompletion.create_or_find_by!(user: user, quest_key: task.key)
      LedgerEntry.grant!(user: user, kind: :quest_completed, source: completion, coins: 0, xp: task.xp,
                         reason: task.name)
    end
  end

  ON_THE_BOARD = 3

  CADENCE_DAYS = 7

  # Deterministic from date+user, not random or stored, so the board only changes mid-week when a quest becomes available.
  def self.board(user, on: nil)
    on ||= user.today
    tasks = rotation(user, on)
    tasks = [ CONNECT_HACKATIME, *tasks ] unless user.hackatime_connected?
    tasks = [ COMPLETE_TUTORIAL, *tasks ] if pin_tutorial?(user)
    tasks = [ FIRST_PROJECT, *tasks ] if pin_first_project?(user)
    tasks = tasks.first(ON_THE_BOARD)

    tasks.map { |task| Standing.new(task, user) }
  end

  def self.find(key) = BY_KEY[key.to_s]

  def self.synced = BY_KEY.values.select(&:synced?).sort_by(&:airtable_field)

  def self.pin_first_project?(user) = user.projects.real.none? || user.tour_seen_at.nil?
  private_class_method :pin_first_project?

  def self.pin_tutorial?(user)
    user.tour_seen_at.nil? || user.tour_seen_at.to_date == user.today
  end
  private_class_method :pin_tutorial?

  def self.period(on) = on.to_date.to_time.to_i / (CADENCE_DAYS * 86_400)

  def self.rotation(user, on)
    seed = period(on) + user.id.to_i
    CATALOGUE.rotate(seed % CATALOGUE.length).select { it.available_to?(user) }.first(ON_THE_BOARD)
  end
  private_class_method :rotation

  class Standing
    attr_reader :task, :done

    def initialize(task, user)
      @task = task
      @user = user
      @done = task.done.call(user).to_i
    end

    def awaiting_check? = !complete? && task.awaiting_check.present? && task.awaiting_check.call(@user)

    def key = task.key
    def name = task.name
    def line = task.line
    def glyph = task.glyph
    def coins = task.coins
    def xp = task.xp
    def target = task.target
    def route = task.route
    def link? = task.link?
    def first? = task.key == FIRST_PROJECT.key

    def counted = done.clamp(0, target)

    def complete? = done >= target

    def remaining = [ target - done, 0 ].max
  end
end
