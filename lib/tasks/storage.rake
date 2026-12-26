# frozen_string_literal: true

namespace :storage do
  desc "Remove location and other metadata from images uploaded before uploads were stripped. Safe to run again"
  task strip_image_metadata: :environment do
    stripped = failed = 0

    StripsImageMetadata.pending.find_each(batch_size: 100) do |blob|
      blob.strip_stored_metadata!
      stripped += 1
    rescue StandardError => e
      failed += 1
      puts "blob #{blob.id}: #{e.class} #{e.message}"
    end

    puts "stripped #{stripped} images, #{failed} failed"
  end
end
