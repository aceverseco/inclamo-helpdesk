# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The operator's one run that gives the storefront chats made before an
    # upgrade the settings a new one starts with (StorefrontChatSettings), one
    # after the other, with a line about each and a total. Only chats made
    # before the time the operator names, that of the upgrade: a later one
    # started with the settings, so a default of Chatwoot's in it is a choice
    # of its team.
    class StorefrontSettingsReport
      # `made_before` is nil when the text names no moment in the past.
      attr_reader :made_before, :rows

      def initialize(made_before)
        @made_before = past_moment(made_before.to_s.strip)
        @rows = @made_before ? made_earlier : []
        @counts = Hash.new(0)
      end

      # A chat that fails to save is told of and does not stop the others.
      def each_line
        rows.each do |row|
          account_id = row.account_id
          outcome, words = complete(row)
          @counts[outcome] += 1
          yield "#{row.shop_domain}, account #{account_id}: #{words}"
        end
      end

      def total
        "#{rows.size} #{'store'.pluralize(rows.size)}: #{@counts[:changed]} changed, #{@counts[:right]} with nothing to change, #{@counts[:failed]} failed"
      end

      private

      # A time without its zone could be read as another moment, so it is not taken.
      def past_moment(text)
        return unless text.match?(/(?:Z|[+-]\d{2}:\d{2})\z/i)

        moment = Time.iso8601(text)
        moment if moment.past?
      rescue ArgumentError
        nil
      end

      def made_earlier
        ProvisionedAccount.joins(:storefront_inbox).where('inboxes.created_at < ?', made_before).order(:id).to_a
      end

      def complete(row)
        changed = StorefrontChatSettings.complete!(row.storefront_inbox)
        changed.any? ? [:changed, "changed #{changed.join(', ')}"] : [:right, 'nothing to change']
      rescue StandardError => e
        [:failed, "not changed, #{e.class.name}"]
      end
    end
  end
end
