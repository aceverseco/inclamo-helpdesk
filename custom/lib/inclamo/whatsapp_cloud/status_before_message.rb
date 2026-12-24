# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Meta says that a message failed, and no message here has that id: it may
    # be a moment from being saved. Webhooks::WhatsappEventsJob asks again.
    class StatusBeforeMessage < StandardError; end
  end
end
