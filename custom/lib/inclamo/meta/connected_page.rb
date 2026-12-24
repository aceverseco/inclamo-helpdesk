# frozen_string_literal: true

module Inclamo
  module Meta
    # Channel::FacebookPage: keeps the one subscription of a Page
    # (PageSubscription) right when Chatwoot writes it. Prepended in
    # custom/config/overlay.rb: the callbacks call these methods by name, and
    # a callback of our own would run before Chatwoot's.
    module ConnectedPage
      # Chatwoot subscribes a Page to private messages only, which would end
      # the comments another account set up for the same Page.
      def subscribe
        super.tap { SubscriptionJob.perform_later(page_id) if MetaCommentSource.of_page(page_id).exists? }
      end

      # Chatwoot takes the app off the Page, whoever else has it connected:
      # another account's inbox would receive nothing any more. It is taken off
      # with the last one that has the Page at Meta; before that, just what
      # nobody wants now: at once, since the token that goes may be the only one
      # Meta lets do it, and again when the inbox is gone for good.
      def unsubscribe
        return super unless held_by_another?

        SubscriptionJob.perform_later(page_id)
        PageSubscription.reconcile(page_id)
      end

      # A new token may be able to do what the old one could not. The app may
      # also have been taken off the Page while the old one was dead, and
      # Chatwoot does not subscribe a Page again.
      def reauthorized!
        super.tap { SubscriptionJob.perform_later(page_id) }
      end

      private

      # An id of a Page in someone's inbox proves nothing: Chatwoot stores
      # whatever id and token it is given, and whoever leaves must be able to end
      # the Page's messages here. No fault in finding it out may stop a deletion.
      def held_by_another?
        PageSubscription.held?(page_id, self.class.where(page_id: page_id).where.not(id: id).map(&:page_access_token))
      rescue StandardError => e
        Rails.logger.error("Inclamo: it is not known who else has Page #{page_id}. #{e.class}")
        false
      end
    end
  end
end
