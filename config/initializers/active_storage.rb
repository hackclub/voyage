Rails.application.config.to_prepare do
  ActiveStorage::Blob.prepend(StripsUploadMetadata)

  # A blob replaced right after upload is purged while its analysis runs. PurgeJob deletes the row before the
  # file, so a missing file with the row still present is a lost file and is reported.
  ActiveStorage::AnalyzeJob.discard_on ActiveStorage::FileNotFoundError do |job, error|
    blob = job.arguments.first
    Sentry.capture_exception(error, extra: { blob_id: blob.id }) if ActiveStorage::Blob.exists?(blob.id)
  end
end
