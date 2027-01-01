# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # Copies the files of new messages into the helpdesk's storage, before
      # anything of the dialog is locked or filed. A file that does not come is
      # asked for once more at once; then its message goes in without it, with a
      # line in its place, and holds up nothing.
      #
      # Files may take a while: after TIME_LIMIT no other is begun, and the one
      # that is still coming is given up. The message that then lacks one, and all
      # after it, are left for the next reading. Only the first with files here
      # goes in with what there is, or one with a great many would never come in.
      class Files
        TIME_LIMIT = 30 # seconds
        TRIES = 2

        # Yields the copies; those that got no place in a conversation are
        # deleted afterwards.
        def self.copy(connection, entries)
          files = new(connection)
          files.copy(entries)
          yield files
        ensure
          files.forget_unused
        end

        # The first message that is left for the next reading, or nil.
        attr_reader :left_from

        def initialize(connection)
          @connection = connection
          @ends_at = now + TIME_LIMIT
          @copies = {}
          @made = []
        end

        def copy(entries)
          @left_from = entries.find { |entry| entry.files.present? && !copied?(entry) }
        end

        # [[file, its copy or nil]] of a message.
        def of(entry)
          entry.files.to_a.zip(@copies.fetch(entry.external_id, []))
        end

        def forget_unused
          used = ActiveStorage::Attachment.where(blob_id: @made.map(&:id)).pluck(:blob_id)
          @made.each { |blob| blob.purge_later if used.exclude?(blob.id) }
        rescue ActiveRecord::ActiveRecordError => e
          Rails.logger.warn("[inclamo] copies of files of #{@connection.platform} were not deleted: #{e.class.name}")
        end

        private

        # False where the time ended in the middle of a message, unless it is the
        # first one.
        def copied?(entry)
          copies = entry.files.map { |file| over? ? :late : copy_of(file) }
          return false if copies.include?(:late) && @copies.any?

          @copies[entry.external_id] = copies.map { |copy| copy unless copy == :late }
          true
        end

        def now
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end

        def over?
          now >= @ends_at
        end

        def copy_of(file)
          tries = 0
          begin
            tries += 1
            store(file).tap { |blob| @made << blob }
          rescue Error::Throttled, Error::Unauthorized
            raise # Not about this file: the reading ends.
          rescue StandardError => e
            retry if tries < TRIES && passing?(e) && !over?
            report(e)
            :late if passing?(e) && over?
          end
        end

        def passing?(error)
          [Error::NotFound, Error::Refused, Error::Forbidden].none? { |lasting| error.is_a?(lasting) }
        end

        # One call to the platform, and only then our own storage.
        def store(file)
          Tempfile.create('inclamo-marketplace', binmode: true) do |copy|
            Marketplaces.with_fresh_token(@connection, purpose: :poll) do |adapter|
              in_time { adapter.open_file(file) { |content| IO.copy_stream(content, copy) } }
            end
            copy.rewind
            ActiveStorage::Blob.create_and_upload!(io: copy, filename: file.name.presence || 'file', content_type: file.content_type)
          end
        end

        # The limits of a connection are of one wait each, and a file that comes
        # drop by drop never meets them.
        def in_time(&)
          ::Timeout.timeout([@ends_at - now, 1].max, &)
        rescue ::Timeout::Error
          raise Error::Timeout, 'the file took too long'
        end

        # Neither the name of a file nor its address belongs in a log.
        def report(error)
          Rails.logger.warn("[inclamo] a file of #{@connection.platform} of connection #{@connection.id} was not copied: #{error.class.name}")
        end
      end
    end
  end
end
