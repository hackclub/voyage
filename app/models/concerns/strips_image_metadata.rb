# frozen_string_literal: true

# Prepended to ActiveStorage::Blob, so every upload and every generated variant goes through it.
module StripsImageMetadata
  UNSTRIPPED = "metadata IS NULL OR metadata NOT LIKE '%\"metadata_stripped\":true%'"

  def self.pending = ActiveStorage::Blob.where(content_type: ImageMetadata::TYPES).where(UNSTRIPPED)

  def unfurl(io, identify: true)
    super
    return unless content_type.in?(ImageMetadata::TYPES)

    @stripped_io = ImageMetadata.strip(io)
    super(@stripped_io, identify: false)
    metadata["metadata_stripped"] = true
  rescue ImageMetadata::UnreadableImage => e
    # Not stored as an image, so the models' content type validations refuse it.
    Rails.logger.warn("[image_metadata] #{e.message}")
    self.content_type = ActiveStorage.binary_content_type
  end

  def upload_without_unfurling(io) = super(@stripped_io || io)

  # Keeps the key, because URLs containing it are stored outside the app. update_columns avoids touching the
  # records that own the file, which are sorted by updated_at.
  def strip_stored_metadata!
    with_lock do
      # Not `open`, which checks the checksum: an interrupted run leaves a stripped file with the old checksum.
      stored = StringIO.new(download)
      @stripped_io = ImageMetadata.strip(stored)
      self.checksum = compute_checksum_in_chunks(@stripped_io)
      upload_without_unfurling(@stripped_io) unless compute_checksum_in_chunks(stored) == checksum
      update_columns(checksum:, byte_size: @stripped_io.size, metadata: metadata.merge("metadata_stripped" => true))
    end
  ensure
    @stripped_io&.close!
    @stripped_io = nil
  end
end
