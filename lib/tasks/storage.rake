# frozen_string_literal: true

namespace :storage do
  desc "Remove location and other metadata from images and videos uploaded before uploads were stripped. Safe to run again"
  task strip_metadata: :environment do
    stripped = failed = 0

    StripsUploadMetadata.pending.find_each(batch_size: 100) do |blob|
      blob.strip_stored_metadata!
      stripped += 1
    rescue StandardError => e
      failed += 1
      puts "blob #{blob.id}: #{e.class} #{e.message}"
    end

    puts "stripped #{stripped} files, #{failed} failed"
  end
end
