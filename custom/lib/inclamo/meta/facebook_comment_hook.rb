# frozen_string_literal: true

module Inclamo
  module Meta
    # Facebook's deliveries end in the facebook-messenger library
    # (Facebook::Messenger::Server, mounted at /bot), which checks the
    # signature, hands private messages over and drops everything else without a
    # word. The comments are taken here before that. Prepended in
    # custom/config/overlay.rb; the library outlives a reload of the code, so
    # what is called is named from the root.
    module FacebookCommentHook
      private

      def trigger(events)
        begin
          ::Inclamo::Meta::CommentEvents.take('facebook', events['entry'])
        rescue StandardError => e
          Rails.logger.error("Inclamo: notices of comments from Facebook were not taken. #{e.class}")
          # Meta repeats a delivery that failed: the comments are not lost, and
          # private messages would come twice.
          return @response.status = 503 unless ::Inclamo::Meta::CommentEvents.private_messages?(events['entry'])
        end
        super
      end
    end
  end
end
