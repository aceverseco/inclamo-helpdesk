# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # The keys of a dialog's messages while they are filed: what is here
      # already, what was tried, and what is passed over. One message that
      # cannot be filed is tried TRIES times, after the waits of a dialog that
      # failed; a reading that comes sooner, for a newer message, does not count.
      class Keys
        TRIES = 3

        # `connection` only names the shop in the log.
        def initialize(thread, connection)
          @thread = thread
          @connection = connection
        end

        # By the platform's id, as they are now.
        def of(messages)
          @thread.message_keys.where(external_id: messages.map(&:external_id)).index_by(&:external_id)
        end

        # `untold`: Chatwoot tells of the message once it is saved (Untold).
        def filed!(entry, message_id, untold: false)
          key(entry).update!(kind: 'received', chatwoot_message_id: message_id, reason: nil, untold: untold, edited_at: entry.message.edited_at)
        end

        # The text the platform shows now is here. `print`: of a reply of ours,
        # how it is known from now on.
        def corrected!(entry, print: entry.key.fingerprint)
          entry.key.update!(edited_at: entry.message.edited_at, fingerprint: print)
        end

        # Passed over: the line about it, where there is a conversation, is
        # `message_id`.
        def passed_over!(entry, message_id, reason: Inclamo::MarketplaceMessageKey::PASSED_OVER, untold: false)
          key(entry).update!(kind: 'skipped', chatwoot_message_id: message_id, reason: reason, untold: untold)
        end

        # Part of the past that is not shown.
        def left_out!(entries)
          known, unknown = entries.partition(&:key)
          known.each { |entry| passed_over!(entry, nil, reason: 'past') }
          rows = unknown.map { |entry| { thread_id: @thread.id, external_id: entry.external_id, kind: 'skipped', reason: 'past' } }
          Inclamo::MarketplaceMessageKey.insert_all!(rows) if rows.any? # rubocop:disable Rails/SkipsModelValidations
        end

        # Answers whether that was the last try. The key is read again: the one at
        # hand may hold what was undone with the message.
        def failed!(entry, error)
          entry.key = Inclamo::MarketplaceMessageKey.find_by(thread_id: @thread.id, external_id: entry.external_id)
          key = key(entry)
          if key.new_record? || Time.current >= key.updated_at + Pace.own(Pace::DIALOG_WAITS[key.attempts - 1])
            key.update!(attempts: key.attempts + 1)
            report(entry, key, error)
          end
          key.attempts >= TRIES
        end

        # Those the platform has not shown for a day are not there any more. Until
        # then an answer that lacks them is not taken at its word.
        def forget_gone!(messages)
          gone = @thread.message_keys.tried.where(updated_at: ..1.day.ago).where.not(external_id: messages.map(&:external_id))
          gone.find_each { |key| key.update!(kind: 'skipped', reason: 'gone') }
        end

        private

        def key(entry)
          entry.key ||= Inclamo::MarketplaceMessageKey.new(thread_id: @thread.id, kind: 'received', external_id: entry.external_id)
        end

        # Never an error's own words: they may quote the message.
        def report(entry, key, error)
          why = error ? "#{error.class.name} at #{error.backtrace&.first}" : 'its content makes no sense'
          Rails.logger.warn("[inclamo] message #{entry.external_id} of #{@connection.platform}, connection #{@connection.id}, " \
                            "was not filed, try #{key.attempts} of #{TRIES}: #{why}")
        end
      end
    end
  end
end
