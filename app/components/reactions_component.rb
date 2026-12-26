# frozen_string_literal: true

class ReactionsComponent < Ui::BaseComponent
  MAIN_ACTIONS = "pointerenter->reactions#hover pointerleave->reactions#leave pointerdown->reactions#hold " \
                 "pointermove->reactions#move pointerup->reactions#release pointercancel->reactions#release " \
                 "contextmenu->reactions#menu click->reactions#main"

  def initialize(record:, viewer:, reactions:)
    @record = record
    @viewer = viewer
    @reactions = reactions
  end

  private

  attr_reader :record, :viewer, :reactions

  delegate :total, :mine, to: :reactions

  def author? = viewer.present? && viewer.id == (record.is_a?(Devlog) ? record.user_id : record.author_id)

  def can_react? = viewer.present? && viewer.onboarded? && !author?

  # Comments show nothing until someone reacts; a devlog always shows its Like label.
  def placeholder? = !can_react? && total.zero? && record.is_a?(Devlog)

  def main_kind = mine || Reactions::KINDS.fetch("like")

  def picker_id = helpers.dom_id(record, :reaction_picker)

  def submit_value(kind) = kind == mine ? { name: "_method", value: "delete" } : { name: "kind", value: kind.key }

  def option_label(kind) = kind == mine ? "Remove your #{kind.name} reaction" : kind.name

  def total_label = helpers.pluralize(total, "reaction")
end
