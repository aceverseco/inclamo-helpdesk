# frozen_string_literal: true

module Inclamo
  module Comments
    # Instagram's webhook ends in Chatwoot's Webhooks::InstagramEventsJob, which
    # takes every entry with `changes` for Meta's test of direct messages. An
    # entry with comments is taken here instead, and only what else it holds goes
    # on; every other entry goes on as it came. Prepended in
    # custom/config/overlay.rb, where the job also stops logging its arguments:
    # they hold the comments.
    module InstagramWebhook
      private

      def process_single_entry(entry)
        return super unless Events.take(INSTAGRAM, [entry]).positive?

        others = Array(entry[:changes]).reject { |change| Events.comment_event?(INSTAGRAM, change) }
        return if others.empty? && entry[:messaging].blank? && entry[:standby].blank?

        super(entry.merge(changes: others))
      end
    end
  end
end
