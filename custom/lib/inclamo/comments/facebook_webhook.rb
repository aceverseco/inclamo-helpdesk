# frozen_string_literal: true

module Inclamo
  module Comments
    # Facebook's webhook ends in the facebook-messenger library
    # (Facebook::Messenger::Server, mounted at /bot), which checks the
    # signature, triggers the events of direct messages and drops the rest. The
    # comment events of a Page's feed are taken here first; the library then
    # goes on as before with everything it got. Prepended in
    # custom/config/overlay.rb. The library outlives a reload of the code, so the
    # module names what it calls from the root.
    module FacebookWebhook
      private

      def trigger(events)
        begin
          ::Inclamo::Comments::Events.take('facebook', events['entry'])
        rescue StandardError => e
          # Direct messages come in the same call and must not be lost with it.
          Rails.logger.error("[inclamo comments] a Facebook comment event was not taken: #{e.class.name}")
        end
        super
      end
    end
  end
end
