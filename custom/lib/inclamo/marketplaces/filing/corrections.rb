# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # Gives a message that is here the text it was corrected to on the platform.
      # It keeps its place, and says when it was changed: an answer given before
      # may not fit it any more. Chatwoot tells of it as of any message that
      # changes, which opens no conversation and gives nobody a turn.
      class Corrections
        # What Chatwoot keeps of a message's translation. Of a text that is gone
        # the page would still show it, in place of the new one.
        OF_THE_TEXT = %w[translations translation_failed translation_provider source_language].freeze

        # `adapter` is the platform's class.
        def initialize(thread, form, keys, adapter)
          @thread = thread
          @form = form
          @keys = keys
          @adapter = adapter
        end

        # In the transaction of Filing, with the dialog locked. Each is looked at
        # once, whatever comes of it.
        def write(entries)
          entries.each do |entry|
            message = Message.lock.find_by(id: entry.key.chatwoot_message_id, conversation_id: @thread.conversation_id)
            entry.key.sent? ? correct_reply(entry, message) : correct(entry, message)
          end
        end

        private

        def correct(entry, message)
          show(entry, message, @form.corrected(entry, message.content)) if message
          @keys.corrected!(entry)
        end

        # A reply of ours that somebody corrected in the platform's cabinet. One
        # that left in several texts is not put together again: it keeps its text
        # and says that it was changed. Elsewhere the new text is what the part is
        # known by from now on, or Retry would find the rest of the reply cut
        # otherwise.
        def correct_reply(entry, message)
          print = Marketplaces.adapter(@thread.connection, purpose: :reply).fingerprint(entry.message)
          return @keys.corrected!(entry) unless message && print != entry.key.fingerprint && entry.message.text.present?

          if whole_text?(entry, message)
            show(entry, message, @form.corrected(entry, nil))
            @keys.corrected!(entry, print: print)
          else
            change(entry, message, message.content)
            @keys.corrected!(entry)
          end
        end

        # The text leaves before the files, so it is the first part, and it is all
        # of the text where that fits into one.
        def whole_text?(entry, message)
          limit = @adapter.rules.text_limit
          first = Inclamo::MarketplaceMessageKey.parts_of(message.id).first
          first&.id == entry.key.id && (limit.nil? || message.content.to_s.size <= limit)
        end

        def show(entry, message, content)
          change(entry, message, content) unless content.nil? || content == message.content
        end

        # Not one the team has deleted: its text is gone for good. What Chatwoot
        # has against the message today does not keep the new text out.
        def change(entry, message, content)
          return if message.deleted

          kept = message.content_attributes
          kept = kept.except(*OF_THE_TEXT) if content != message.content
          message.content = content
          message.content_attributes = kept.merge(@form.corrected_marks(entry))
          message.save!(validate: false)
        end
      end
    end
  end
end
