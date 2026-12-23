# frozen_string_literal: true

class OutcomeComponent < Ui::BaseComponent
  def initialize(project:, celebrate: true, line: nil)
    @project = project
    @celebrate = celebrate
    @line = line
  end

  def render? = outcome.present?

  private

  attr_reader :project, :celebrate

  def outcome = @outcome ||= Outcome.for(project)

  def line = @line || outcome.line

  def summary = outcome.summary(line: line)

  delegate :tier, :glyph, :tone, :headline, :key, :verdict_words,
           :coins, :paid?, :coins_total, :xp_total, :level, :leveled_up?,
           :badges, :reveal?, :rung, :marker, to: :outcome

  def discussable? = marker.discussable_by?(helpers.current_user)

  def reply_label
    count = marker.review_comments.count
    count.zero? ? "Reply" : pluralize(count, "comment")
  end

  def wrapper_attrs
    { class: "outcome plate plate__body",
      data: { controller: "outcome",
              outcome_tier_value: celebrate ? tier : 0,
              outcome_once_value: key } }
  end

  CREST_ICONS = { "⚑" => :flag, "✔" => :check, "↺" => :arrow_path }.freeze

  def crest_icon = CREST_ICONS.fetch(glyph, :star)

  def crest_classes
    tone_class = { green: "outcome__crest--green", red: "outcome__crest--red" }.fetch(tone, "outcome__crest--gold")
    "outcome__crest #{tone_class}"
  end

  def meter_label = rung.next_level ? "#{xp_total} XP, #{rung.to_go} XP to level #{rung.next_level.last}" : "#{xp_total} XP"
end
