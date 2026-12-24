# frozen_string_literal: true

module Inclamo
  module Meta
    # What is bound to a publication, as the workspace shows it. A product is
    # stored by its id alone, so its title, picture and state are the store's
    # own of this moment (Shopify::ProductFacts).
    class BindingPresenter
      # `bindings` are the rows about to be shown: their products are asked for together.
      def initialize(products, bindings)
        @products = products.fetch(bindings.filter_map(&:product_gid))
      end

      # `binding` may be nil: nothing was ever bound.
      def call(binding)
        by = binding&.updated_by
        {
          revision: binding&.revision.to_i, product: @products[binding&.product_gid], url: binding&.url,
          updated_at: binding&.updated_at&.iso8601(6), updated_by: by && { id: by.id, name: by.available_name }
        }
      end
    end
  end
end
