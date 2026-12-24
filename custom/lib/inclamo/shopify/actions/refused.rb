# frozen_string_literal: true

module Inclamo
  module Shopify
    module Actions
      # The store said no: nothing was changed.
      class Refused < StandardError
        attr_reader :code

        def initialize(code, message = nil)
          super(message || code)
          @code = code
        end
      end
    end
  end
end
