# frozen_string_literal: true

module Airtable
  # Fetched one record at a time from the second-pass review page: the index never touches Airtable.
  class YswsRecord
    SUBMIT_FIELD = "Automation - Submit to Unified YSWS"
    UNIFIED_RECORD_FIELD = "Automation - YSWS Record ID"

    class << self
      def fetch(review)
        raise ArgumentError, "the round was never exported" if review.airtable_record_id.blank?

        new(client.record(table: config.ysws_table, id: review.airtable_record_id))
      end

      def submit!(review)
        client.update_record(table: config.ysws_table, id: review.airtable_record_id,
                             fields: { SUBMIT_FIELD => true })
      end

      # `corrections` maps each changed ReviewReturn field to its new text; the round already carries the new
      # column values, unsaved. Only the cells behind those fields are written.
      def patch_corrections!(review, corrections)
        row = YswsRow.new(review)
        cells = {}
        cells[YswsRow::TECHNICAL_FIELD] = row.technical_features if corrections.key?(:technical_features)
        cells[YswsRow::ALTERNATE_TRACKING_FIELD] = review.alternate_tracking.presence if corrections.key?(:alternate_tracking)
        cells[YswsRow::DEFLATION_FIELD] = row.deflation if corrections.key?(:adjustment_reason)
        if corrections.key?(:approval_justification)
          cell = fetch(review).fields[YswsRow::ADDITIONAL_FIELD].to_s
          cells[YswsRow::ADDITIONAL_FIELD] = YswsRow.with_hour_justification(cell, corrections[:approval_justification])
        end
        client.update_record(table: config.ysws_table, id: review.airtable_record_id, fields: cells)
      end

      # Inserts the line into the cell as it stands in Airtable, so hand edits to the cell are kept.
      def add_hour_justification!(review, dry_run: false)
        line = YswsRow.new(review).hour_justification_line
        return :no_text if line.nil?

        cell = fetch(review).fields[YswsRow::ADDITIONAL_FIELD].to_s
        return :already_present if cell.include?(YswsRow::HOUR_JUSTIFICATION_LABEL)

        updated = cell.sub(/^Reviewer: .*$/) { |reviewer_line| "#{reviewer_line}\n#{line}" }
        return :no_reviewer_line if updated == cell

        unless dry_run
          client.update_record(table: config.ysws_table, id: review.airtable_record_id,
                               fields: { YswsRow::ADDITIONAL_FIELD => updated })
        end
        :added
      end

      # The deflation cell quotes the approved hours, so it is rewritten with them.
      def patch_hours!(review)
        client.update_record(table: config.ysws_table, id: review.airtable_record_id,
                             fields: { YswsRow::HOURS_FIELD => review.approved_hours,
                                       YswsRow::DEFLATION_FIELD => YswsRow.new(review).deflation })
      end

      def patch_deflation!(review)
        client.update_record(table: config.ysws_table, id: review.airtable_record_id,
                             fields: { YswsRow::DEFLATION_FIELD => YswsRow.new(review).deflation })
      end

      def delete!(review)
        client.delete_record(table: config.ysws_table, id: review.airtable_record_id)
      end

      def config = Rails.application.config.airtable

      def client = Client.new(base_id: config.ysws_base_id)
    end

    def initialize(record)
      @record = record
    end

    def id = @record["id"]

    def fields = @record["fields"] || {}

    def created_time = @record["createdTime"]

    def submitted? = !!fields[SUBMIT_FIELD]

    def address_missing? = fields["Address (Line 1)"].blank?

    def web_url
      table_id = self.class.client.table_id(self.class.config.ysws_table)
      return nil if table_id.blank?

      "https://airtable.com/#{self.class.config.ysws_base_id}/#{table_id}/#{id}"
    end

    def unified_record_value = fields[UNIFIED_RECORD_FIELD].presence

    def unified_record_link
      value = unified_record_value
      return nil if value.blank?
      return value if value.to_s.start_with?("http")

      prefix = self.class.config.unified_db_url_prefix
      prefix.presence && "#{prefix}#{value}"
    end
  end
end
