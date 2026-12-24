# frozen_string_literal: true

module Inclamo
  module Comments
    # Takes the comment events out of a verified Meta webhook (capability
    # social-comments), off the request: while the platform is on they go to
    # EventsJob, while it is off they are counted and dropped. Called by the two
    # hooks below Chatwoot's own webhooks, FacebookWebhook and InstagramWebhook,
    # which have checked the signature by then.
    module Events
      # Comments during a live video are taken from Chatwoot's job too, which would
      # fail on them, and are not shown (Receiving::Instagram).
      INSTAGRAM_FIELDS = %w[comments live_comments].freeze

      module_function

      # entries: Meta's `entry` list. A change is an event of a comment when it
      # is of the platform's field and, in a Page's feed, about a comment.
      # Answers how many there were.
      def take(platform, entries)
        found = Array(entries).filter_map { |entry| comment_changes(platform, entry) }
        return 0 if found.empty?

        if Comments.enabled?(platform)
          EventsJob.perform_later(platform, found)
        else
          found.each { |entry| Inclamo::CommentAccount.count_dropped!(platform, entry['id'], entry['changes'].size) }
        end
        found.sum { |entry| entry['changes'].size }
      end

      def comment_event?(platform, change)
        return false unless change.is_a?(Hash)

        field, value = change.values_at('field', 'value')
        case platform
        when FACEBOOK then field == 'feed' && value.is_a?(Hash) && value['item'] == 'comment'
        when INSTAGRAM then INSTAGRAM_FIELDS.include?(field)
        end
      end

      # { "id" => the account's id, "time" => ..., "changes" => [...] } with the
      # comment events of the entry only, or nil.
      def comment_changes(platform, entry)
        return unless entry.respond_to?(:to_h)

        entry = entry.to_h.deep_stringify_keys
        changes = Array(entry['changes']).select { |change| comment_event?(platform, change) }
        entry.slice('id', 'time').merge('changes' => changes) if changes.any?
      end
      private_class_method :comment_changes
    end
  end
end
