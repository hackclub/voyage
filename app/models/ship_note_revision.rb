# frozen_string_literal: true

# The text a ship note had before an edit. `created_at` is when it was replaced.
class ShipNoteRevision < ApplicationRecord
  belongs_to :project_event
end
