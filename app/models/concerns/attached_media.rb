# frozen_string_literal: true

# Enforced at the model layer, not just the form's `accept` attribute, so a direct write is checked too.
module AttachedMedia
  extend ActiveSupport::Concern

  # GIFs would lose their animation, and the image's libvips may not read AVIF, so both are shown as uploaded.
  RESIZABLE_TYPES = %w[image/png image/jpeg image/webp].freeze

  LOCATION_MESSAGE = "has location data we can't remove. Export it again with location turned off, then re-upload."

  DISPLAY_PRELOAD = { blob: { variant_records: { image_attachment: :blob } } }.freeze

  def resizable_attachment?(name) = public_send(name).blob&.content_type.in?(RESIZABLE_TYPES)

  def attachment_for_display(name, variant = nil) = display_url(public_send(name), variant)

  # An unprocessed variant keeps the redirect route so image processing never runs inside a page render.
  def display_url(attachment, variant = nil)
    resized = variant && attachment.blob&.content_type.in?(RESIZABLE_TYPES)
    media = resized ? attachment.variant(variant) : attachment
    return media unless attachment.blob&.service&.public?

    resized ? (media.image&.url || media) : media.url
  end

  class_methods do
    def validates_attached_media(name, types:, max_bytes:, type_message:, size_message:, max_count: nil,
                                 count_message: nil)
      validate do
        attached = public_send(name)
        next unless attached.attached?

        blobs = attached.respond_to?(:attachments) ? attached.attachments.map(&:blob) : [ attached.blob ]

        errors.add(name, format(count_message, count: max_count)) if max_count && blobs.size > max_count
        errors.add(name, type_message) if blobs.any? { |blob| !blob.content_type.in?(types) }
        errors.add(name, LOCATION_MESSAGE) if blobs.any?(&:location_retained?)
        if blobs.any? { |blob| blob.byte_size.to_i > max_bytes }
          errors.add(name, format(size_message, mb: max_bytes / 1.megabyte))
        end
      end
    end
  end
end
