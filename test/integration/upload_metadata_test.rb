# frozen_string_literal: true

require "test_helper"
require "exiftool_vendored"
require "open3"
require "rake"
require "vips"

class UploadMetadataTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  LOCATION_TAGS = %w[-GPSLatitude=51.5 -GPSLatitudeRef=N -GPSLongitude=1.2 -GPSLongitudeRef=E
                     -XMP:GPSLatitude=51.5 -XMP:City=London].freeze
  LOCATION_PATTERN = /GPS|City/

  setup do
    @dir = Dir.mktmpdir
    @user = create_user
    @project = create_project(user: @user, hackatime_names: %w[thing])
  end

  teardown { FileUtils.remove_entry(@dir) }

  def exiftool(*args)
    output, status = Open3.capture2e("perl", ExiftoolVendored.path_to_exiftool, *args)
    assert status.success?, output
    output
  end

  def tagged_photo(extension)
    path = File.join(@dir, "photo.#{extension}")
    frame = Vips::Image.black(64, 40, bands: 3).copy(interpretation: :srgb)
    if extension == "gif"
      frames = frame.join((frame + 200).cast(:uchar), :vertical)
      frames = frames.mutate { |image| image.set_type!(GObject::GINT_TYPE, "page-height", 40) }
      frames.write_to_file(path)
    else
      frame.write_to_file(path)
    end
    exiftool("-overwrite_original", "-Orientation#=6", *LOCATION_TAGS, path)
    assert_match LOCATION_PATTERN, exiftool("-s", "-a", path)
    path
  end

  def stored_tags(blob)
    path = File.join(@dir, "stored-#{blob.id}")
    File.binwrite(path, blob.download)
    exiftool("-s", "-a", path)
  end

  def assert_stripped(blob)
    assert_no_match LOCATION_PATTERN, stored_tags(blob)
    assert_equal OpenSSL::Digest::MD5.base64digest(blob.download), blob.checksum
    assert_equal blob.download.bytesize, blob.byte_size
  end

  # Writes the file under the blob's key directly, as uploads were stored before stripping existed.
  def store_unstripped(blob, path)
    bytes = File.binread(path)
    blob.service.upload(blob.key, StringIO.new(bytes))
    blob.update_columns(checksum: OpenSSL::Digest::MD5.base64digest(bytes), byte_size: bytes.bytesize,
                        metadata: blob.metadata.except("metadata_stripped"))
  end

  def run_backfill
    Rails.application.load_tasks unless Rake::Task.task_defined?("storage:strip_metadata")
    Rake::Task["storage:strip_metadata"].reenable
    capture_io { Rake::Task["storage:strip_metadata"].invoke }.first
  end

  %w[jpg png webp gif avif].each do |extension|
    test "a #{extension} added to a devlog draft is stored without its location" do
      sign_in_as(@user)
      photo = tagged_photo(extension)
      original = File.binread(photo)

      post project_devlog_draft_attachments_path(@project),
           params: { media: [ Rack::Test::UploadedFile.new(photo, Marcel::MimeType.for(name: photo)) ] }

      assert_response :success
      blob = @project.reload_devlog_draft.media.sole.blob
      assert_stripped blob
      assert_match(/Orientation.*Rotate 90 CW/, stored_tags(blob))
      assert_match(/FrameCount\s*: 2/, stored_tags(blob)) if extension == "gif"
      assert_equal original, File.binread(photo)

      FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
      File.write(Rails.root.join("tmp/screenshots/stripped_#{extension}_tags.txt"), stored_tags(blob))
    end
  end

  test "images attached from a string or an open file are stripped without changing the source file" do
    photo = tagged_photo("jpg")
    original = File.binread(photo)

    @user.avatar.attach(io: StringIO.new(original), filename: "a.jpg", content_type: "image/jpeg")
    assert_stripped @user.avatar.blob

    File.open(photo) { |file| @project.screenshot.attach(io: file, filename: "b.jpg", content_type: "image/jpeg") }
    assert_stripped @project.screenshot.blob
    assert_equal original, File.binread(photo)
  end

  test "an image that can't be read is refused by the draft form" do
    sign_in_as(@user)
    photo = tagged_photo("jpg")
    File.truncate(photo, 60)

    post project_devlog_draft_attachments_path(@project), params: { media: [ Rack::Test::UploadedFile.new(photo, "image/jpeg") ] }

    assert_response :unprocessable_content
    assert_includes response.body, "must be an image"
  end

  def post_video(name)
    sign_in_as(@user)
    post project_devlog_draft_attachments_path(@project),
         params: { media: [ Rack::Test::UploadedFile.new(file_fixture(name), Marcel::MimeType.for(name: name)) ] }
  end

  test "a video from a phone is stored without its location and keeps its rotation" do
    post_video("located.mov")

    assert_response :success
    blob = @project.reload_devlog_draft.media.sole.blob
    assert_stripped blob
    assert_match(/Rotation\s*: 270/, stored_tags(blob))
  end

  %w[fragmented.mp4 screen_recording.webm].each do |name|
    test "#{name}, which ExifTool can't rewrite, is stored unchanged when it has no location" do
      post_video(name)

      assert_response :success
      blob = @project.reload_devlog_draft.media.sole.blob
      assert_equal file_fixture(name).binread, blob.download
      assert blob.metadata["metadata_stripped"]
    end
  end

  %w[located_fragmented.mp4 located.webm].each do |name|
    test "#{name}, whose location can't be removed, is refused" do
      assert_no_difference -> { ActiveStorage::Blob.count } do
        post_video(name)
      end

      assert_response :unprocessable_content
      assert_includes CGI.unescapeHTML(response.body), AttachedMedia::LOCATION_MESSAGE
    end
  end

  test "a video whose location isn't valid UTF-8 is refused" do
    sign_in_as(@user)
    path = File.join(@dir, "odd.webm")
    File.binwrite(path, file_fixture("located.webm").binread.sub("+51.5+001.2/".b, "Z\xFCrich \xFF\xFE12".b))

    post project_devlog_draft_attachments_path(@project), params: { media: [ Rack::Test::UploadedFile.new(path, "video/webm") ] }

    assert_response :unprocessable_content
    assert_includes CGI.unescapeHTML(response.body), AttachedMedia::LOCATION_MESSAGE
  end

  test "the backfill strips stored videos and reports the ones it can't" do
    draft = @project.create_devlog_draft!
    draft.media.attach([ screenshot_upload(filename: "located.mov", type: "video/quicktime"),
                         screenshot_upload(filename: "screen_recording.webm", type: "video/webm") ])
    phone, recording = draft.media.map(&:blob).sort_by(&:id)
    store_unstripped(phone, file_fixture("located.mov"))
    store_unstripped(recording, file_fixture("located.webm"))

    output = run_backfill

    assert_stripped phone.reload
    assert_match(/1 failed/, output)
    assert_match(/blob #{recording.id}: UploadMetadata::LocationRetained/, output)
    assert_equal file_fixture("located.webm").binread, recording.download
  end

  test "the backfill strips stored originals and variants in place and skips them on the next run" do
    @project.screenshot.attach(screenshot_upload)
    variant = @project.screenshot.variant(:card).processed.image.blob
    original = @project.screenshot.blob
    store_unstripped(original, tagged_photo("jpg"))
    original.update_columns(content_type: "image/jpeg")
    store_unstripped(variant, tagged_photo("webp"))
    keys = [ original.key, variant.key ]
    @project.update_columns(updated_at: 3.days.ago)
    touched_at = @project.reload.updated_at

    assert_match(/, 0 failed/, run_backfill)

    [ original, variant ].each { |blob| assert_stripped blob.reload }
    assert_equal keys, [ original.key, variant.key ]
    assert_equal touched_at, @project.reload.updated_at
    assert_match(/stripped 0 /, run_backfill)
  end

  test "the backfill finishes a file that was rewritten before its row was updated" do
    @project.screenshot.attach(screenshot_upload)
    blob = @project.screenshot.blob
    store_unstripped(blob, tagged_photo("png"))
    blob.update_columns(checksum: "stale", byte_size: 1)

    run_backfill

    assert_stripped blob.reload
  end

  test "the backfill re-encodes a stored image that ExifTool can't write and reports a truncated one" do
    photo = tagged_photo("webp")
    malformed = ActiveStorage::Blob.create_and_upload!(io: File.open(photo), filename: "malformed.webp")
    truncated = ActiveStorage::Blob.create_and_upload!(io: File.open(photo), filename: "truncated.webp")
    bytes = File.binread(photo)
    File.binwrite(photo, bytes + file_fixture("located.mov").binread)
    store_unstripped(malformed, photo)
    File.binwrite(photo, bytes.first(40))
    store_unstripped(truncated, photo)

    output = run_backfill

    assert_stripped malformed.reload
    image = Vips::Image.new_from_buffer(malformed.download, "")
    assert_equal [ 40, 64 ], [ image.width, image.height ]
    assert_not_includes malformed.download, "+51.5"
    assert_match(/1 failed/, output)
    assert_match(%r{blob #{truncated.id}: UploadMetadata::UnwritableFile .*\(image/webp\)}, output)
    assert_match(/still have their metadata/, output)
    assert_equal bytes.first(40), truncated.download
  end

  test "the backfill reports unreadable and missing files and carries on" do
    broken = ActiveStorage::Blob.create_and_upload!(io: file_fixture("screenshot.png").open, filename: "broken.png")
    missing = ActiveStorage::Blob.create_and_upload!(io: file_fixture("screenshot.png").open, filename: "missing.png")
    good = ActiveStorage::Blob.create_and_upload!(io: file_fixture("screenshot.png").open, filename: "good.png")
    store_unstripped(broken, file_fixture("not_an_image.txt"))
    store_unstripped(missing, tagged_photo("png"))
    missing.service.delete(missing.key)
    store_unstripped(good, tagged_photo("png"))

    output = run_backfill

    assert_match(/2 failed/, output)
    assert_match(/blob #{broken.id}:/, output)
    assert_match(/blob #{missing.id}:/, output)
    assert_equal file_fixture("not_an_image.txt").binread, broken.download
    assert_stripped good.reload
  end
end
