# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # A message of the platform with its key, where it has one, and the time
      # it is shown at here.
      Entry = Struct.new(:message, :key, :at) do
        delegate :external_id, :author, :files, :unreadable, :from_shop?, to: :message

        # Filed, passed over, or a reply of ours: there is nothing to do.
        def settled?
          key.present? && !key.tried?
        end

        # Its text was changed on the platform after it was filed.
        def corrected?
          key.present? && key.behind?(message)
        end

        # Passed over while there was no conversation to say it in.
        def unsaid?
          key.present? && key.passed_over? && key.chatwoot_message_id.nil?
        end
      end
    end
  end
end
