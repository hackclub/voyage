# frozen_string_literal: true

require "exiftool_vendored"
require "open3"

module ImageMetadata
  class UnreadableImage < StandardError; end

  TYPES = %w[image/png image/jpeg image/webp image/gif image/avif].freeze

  # `-config ""` has to come first. The orientation and colour tags are written back because photos display wrong without them.
  STRIP = [ "-config", "", "-m", "-q", "-q", "-overwrite_original_in_place", "-all=", "--icc_profile:all",
            "-tagsfromfile", "@", "-Orientation", "-ColorSpaceTags" ].freeze
  CPU_SECONDS = 20

  # Returns a tempfile without the metadata; `io` is only read. The pixels are not re-encoded.
  def self.strip(io)
    # ExifTool refuses a file whose extension doesn't match its contents, so the copy has none.
    copy = Tempfile.new("image", binmode: true)
    io.rewind
    IO.copy_stream(io, copy)
    copy.flush
    run(copy.path)
    copy.rewind
    copy
  rescue StandardError
    copy&.close!
    raise
  ensure
    io.rewind
  end

  # Exit status 1 means ExifTool couldn't rewrite this file; anything else is a broken install or the CPU limit.
  def self.run(path)
    output, status = Open3.capture2e("perl", ExiftoolVendored.path_to_exiftool, *STRIP, path, rlimit_cpu: CPU_SECONDS)
    return if status.success?
    raise UnreadableImage, output.strip if status.exitstatus == 1

    raise "ExifTool failed (#{status}): #{output.strip}"
  end
  private_class_method :run
end
