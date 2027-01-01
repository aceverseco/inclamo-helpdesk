# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # What became of a message of the shop, by its `status`: 0 new, 1 in
        # moderation, 2 blocked by a moderator, 3 passed, 4 blocked and 5 passed
        # by the automatic check. The buyer does not get a blocked one. A status
        # that is not there, or not known, is no verdict yet.
        Moderation = Data.define(:state, :reason) do
          def self.of(status)
            case Integer(status.to_s, 10, exception: false)
            when 2 then new(state: :blocked, reason: :blocked_by_moderator)
            when 4 then new(state: :blocked, reason: :blocked_automatically)
            when 3, 5 then new(state: :passed, reason: nil)
            else new(state: :waiting, reason: nil)
            end
          end

          def blocked?
            state == :blocked
          end
        end
      end
    end
  end
end
