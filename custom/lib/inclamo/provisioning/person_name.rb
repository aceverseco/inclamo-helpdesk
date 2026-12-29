# frozen_string_literal: true

module Inclamo
  module Provisioning
    # What a new person is called. Visitors of the website read it under every
    # answer, so it is never the person's email: where nobody gave a name, or
    # gave the email for one, it is the part before the @. It is one line of
    # plain text, whatever stands in it.
    module PersonName
      # The longest name a user can have (ApplicationRecord).
      MAX = 255
      EMAIL = /\A([^@\s]+)@[^@\s]+\z/

      module_function

      # The name that was given, nil when there is none.
      def read(given)
        given.gsub(/[[:cntrl:]]/, ' ').squish.first(MAX).presence if given.is_a?(String)
      end

      def of(given, email)
        name = read(given) || email
        name[EMAIL, 1] || name
      end
    end
  end
end
