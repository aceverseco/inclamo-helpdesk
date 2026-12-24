# frozen_string_literal: true

module Inclamo
  module Meta
    # One answer of the gallery: the newest publications of the chosen sources
    # that fit the filter, what is bound to each, and how reading every source
    # went. A source that cannot be read never fails the others.
    class Gallery
      PAGE = 24

      # `sources`: all the member may see; `chosen`: those asked for;
      # `positions` and `passed`: the cursor's (Cursor.load), when there is one.
      def initialize(account_id:, sources:, chosen:, kind: 'all', query: nil, positions: nil, passed: [], fresh: false)
        @account_id = account_id
        @sources = sources
        @checked_at = MetaPostBinding.checked_at
        @catalogue = Shopify::Catalogue.new(account_id)
        @products = Shopify::ProductFacts.new(@catalogue, fresh: fresh)
        @bindings = MetaPostBinding.of_sources(account_id, chosen).includes(:updated_by).index_by(&:key)
        @filter = PublicationFilter.new(kind, query, bindings: @bindings, products: @products)
        @merge = Merge.new(chosen, positions, PageReader.new(fresh: fresh), seen: @filter.names_of(passed))
      end

      def call
        found = @filter.exhausted?(@merge.seen) ? [] : find
        {
          publications: present(found), page: page, sources: @sources.map { |source| source_report(source) },
          catalogue: @catalogue.report, checked_at: @checked_at.iso8601(6)
        }
      end

      private

      def find
        found = []
        @merge.each do |publication|
          found << publication if @filter.fit?(publication)
          break if found.size == PAGE || @filter.exhausted?(@merge.seen)
        end
        found
      end

      def page
        positions = @filter.exhausted?(@merge.seen) ? {} : @merge.positions
        {
          has_more: positions.any?, cursor: (Cursor.dump(positions, @filter.passed(@merge.seen)) if positions.any?),
          searched_to: (@merge.reached&.iso8601 if @merge.interrupted?)
        }
      end

      def present(found)
        presenter = BindingPresenter.new(@products, found.filter_map { |one| @bindings[one.key] })
        found.map do |one|
          {
            ref: PublicationRef.issue(@account_id, one), id: one.shown_id, source: one.source.id, network: one.source.network,
            type: one.type, caption: one.caption, account_name: one.account_name, permalink: one.permalink, preview_url: one.preview_url,
            published_at: one.published_at.iso8601, bindable: one.bindable?, binding: presenter.call(@bindings[one.key])
          }
        end
      end

      # Only what this answer read is said: the status is that of the posts or
      # of the Instagram media, `missing` that of a Page's Reels, and either is
      # nil when its listing was not read. A listing refused for good or read
      # to its end is not read again, and what was said of it stays true.
      def source_report(source)
        read = statuses.fetch(source.id, {})
        {
          id: source.id, network: source.network, inbox_id: source.inbox.id, name: source.name,
          status: read['posts'] || read['media'], missing: missing(read)
        }
      end

      # The Reels are named also when the posts failed: the posts may be read
      # by a later answer, which has nothing to say of Reels refused for good.
      # No part of an Instagram account is read apart.
      def missing(read)
        return ([] if read.key?('media')) unless read.key?('reels')

        read['reels'] == 'ok' ? [] : ['reels']
      end

      def statuses
        @statuses ||= @merge.statuses
      end
    end
  end
end
