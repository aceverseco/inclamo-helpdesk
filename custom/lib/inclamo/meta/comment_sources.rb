# frozen_string_literal: true

module Inclamo
  module Meta
    # Sources as the comments page shows them: what Meta allows for each now,
    # and what was set up for it. Holds no token.
    class CommentSources
      def initialize(account_id, sources, **reading)
        @sources = sources
        @grants = GrantsReader.read(sources.map { |source| source.inbox.channel }.uniq, **reading)
        @setups = MetaCommentSource.where(account_id: account_id).includes(:activated_by).index_by(&:source)
      end

      def call
        @sources.map do |source|
          {
            id: source.id, network: source.network, inbox_id: source.inbox.id, name: source.name,
            access: access(source).to_h, setup: setup(@setups[source.id])
          }
        end
      end

      def access(source)
        CommentAccess.of(source, @grants.fetch(source.inbox.channel_id))
      end

      private

      def setup(row)
        return unless row

        by = row.activated_by
        {
          activated_at: row.activated_at.utc.iso8601, activated_by: by && { id: by.id, name: by.available_name },
          modes: row.modes.slice(*Comments::CHOSEN, *Comments::FIXED.keys),
          subscription: { status: row.subscription_status, problem: row.subscription_problem, checked_at: row.subscription_checked_at&.utc&.iso8601 }
        }
      end
    end
  end
end
