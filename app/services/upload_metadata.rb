# frozen_string_literal: true

require "exiftool_vendored"
require "open3"

module UploadMetadata
  class UnwritableFile < StandardError; end
  class LocationRetained < StandardError; end

  VIDEO_TYPES = %w[video/mp4 video/quicktime video/webm].freeze
  TYPES = (%w[image/png image/jpeg image/webp image/gif image/avif] + VIDEO_TYPES).freeze

  # ExifTool only accepts `-config` as the first argument.
  QUIET = [ "-config", "", "-m", "-q", "-q" ].freeze
  # The orientation and colour tags are written back because photos display wrong without them.
  STRIP = [ "-overwrite_original_in_place", "-all=", "--icc_profile:all",
            "-tagsfromfile", "@", "-Orientation", "-ColorSpaceTags" ].freeze
  # `-ee` also reads the GPS tracks that action cameras and drones record alongside the video.
  LOCATION = [ "-ee", "-s", "-*GPSLatitude*", "-*GPSLongitude*", "-*GPSPosition*", "-*GPSCoordinates*",
               "-*Location*" ].freeze
  CPU_SECONDS = 20

  # Returns a tempfile without the metadata; `io` is only read. Pixels and video streams are not re-encoded.
  def self.strip(io, content_type:)
    # ExifTool refuses a file whose extension doesn't match its contents, so the copy has none.
    copy = Tempfile.new("upload", binmode: true)
    io.rewind
    IO.copy_stream(io, copy)
    copy.flush
    content_type.in?(VIDEO_TYPES) ? strip_video(copy.path) : exiftool(*STRIP, copy.path)
    copy.rewind
    copy
  rescue StandardError
    copy&.close!
    raise
  ensure
    io.rewind
  end

  # ExifTool can't write WebM or fragmented MP4, which screen recorders produce, so those are kept if they hold no location.
  def self.strip_video(path)
    begin
      exiftool(*STRIP, path)
    rescue UnwritableFile => e
      Rails.logger.info("[upload_metadata] #{e.message}")
    end
    raise LocationRetained, "the video's location can't be removed" if location?(path)
  end

  def self.location?(path)
    exiftool(*LOCATION, path).present?
  rescue UnwritableFile
    false
  end

  # Exit status 1 means ExifTool couldn't handle this file; anything else is a broken install or the CPU limit.
  def self.exiftool(*args)
    output, error, status = Open3.capture3("perl", ExiftoolVendored.path_to_exiftool, *QUIET, *args, rlimit_cpu: CPU_SECONDS)
    return output.scrub if status.success?
    raise UnwritableFile, error.scrub.strip if status.exitstatus == 1

    raise "ExifTool failed (#{status}): #{error.scrub.strip}"
  end
  private_class_method :strip_video, :location?, :exiftool
end
