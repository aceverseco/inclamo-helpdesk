# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # The product the agent suggests for a post, for a person to confirm
      # (capability social-comments). It is shown to the team and to the agent, and
      # never offered to a commenter before that.
      module Suggestion
        module_function

        # Answers the Product. Raises NotTaken.
        def suggest!(post, product_id, variant_id)
          raise NotTaken.new(:product_confirmed, :conflict) if post.product_confirmed?

          product = Product.find(post.account, product_id, variant_id)
          post.with_lock do
            raise NotTaken.new(:product_confirmed, :conflict) if post.product_confirmed?

            post.update!(suggested_product_id: product.product_id, suggested_variant_id: product.variant_id,
                         suggested_product_title: product.title.to_s.first(255), suggested_product_at: Time.current)
          end
          product
        rescue NotAllowed => e
          raise NotTaken.new(:product_not_found, :not_found) if e.code == 'product_not_found'

          raise NotTaken.platform_unavailable
        end
      end
    end
  end
end
