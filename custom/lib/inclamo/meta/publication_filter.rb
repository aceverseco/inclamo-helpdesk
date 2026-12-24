# frozen_string_literal: true

module Inclamo
  module Meta
    # Which publications a person asked the gallery for: by what is bound to
    # them, and by a text in the caption, the bound link or the title of the
    # bound product.
    class PublicationFilter
      KINDS = %w[all unbound product link].freeze

      # `bindings`: { publication key => MetaPostBinding } of the chosen
      # sources; `products`: Shopify::ProductFacts.
      def initialize(kind, query, bindings:, products:)
        @kind = kind
        @text = query.to_s.squish.downcase
        @bindings = bindings
        @products = products
      end

      def fit?(publication)
        binding = @bindings[publication.key]
        kind?(binding) && text?(publication, binding)
      end

      # Whether nothing more can fit: everything bound of the kind asked for
      # is among the publications already seen. The others have no known end.
      def exhausted?(seen)
        ends? && wanted.subset?(seen)
      end

      # What the next answer has to know of the publications seen so far, to
      # tell the end by all of them: the ids of their bindings. When there may
      # be more than a cursor holds, the end is told by the pages in hand alone.
      def passed(seen)
        return [] unless ends? && wanted.size <= Cursor::MAX_PASSED

        @bindings.slice(*(wanted & seen)).values.map(&:id)
      end

      # The names of the publications of those bindings, given back by a
      # cursor. An id that is not of the chosen sources names nothing.
      def names_of(passed)
        return [] unless ends?

        ids = passed.to_set
        @bindings.filter_map { |key, binding| key if ids.include?(binding.id) }
      end

      private

      def ends?
        %w[product link].include?(@kind)
      end

      def wanted
        @wanted ||= @bindings.select { |_key, binding| kind?(binding) }.keys.to_set
      end

      def kind?(binding)
        case @kind
        when 'product' then binding&.product_gid.present?
        when 'link' then binding&.url.present?
        when 'unbound' then !binding&.chosen?
        else true
        end
      end

      def text?(publication, binding)
        return true if @text.empty?

        [publication.caption, *(WebLink.forms(binding.url) if binding&.url), titles[binding&.product_gid]].compact.any? { |one| one.squish.downcase.include?(@text) }
      end

      # The titles of all the products bound here: a publication may be found
      # by its product's, wherever it is in the list.
      def titles
        @titles ||= @products.fetch(@bindings.values.filter_map(&:product_gid)).transform_values { |product| product[:title] }
      end
    end
  end
end
