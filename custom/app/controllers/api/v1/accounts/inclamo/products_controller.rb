# frozen_string_literal: true

# The store's catalogue, searched from a conversation by title or SKU. Shared
# by every dialog that picks a product. Open to every member who may see the
# conversation; the connected app needs read_products.
class Api::V1::Accounts::Inclamo::ProductsController < Api::V1::Accounts::Conversations::BaseController
  include Api::V1::Accounts::Inclamo::StoreAnswers

  # GET .../products?query=...&after=...
  def index
    answer_from_catalogue do |catalogue|
      ::Inclamo::Shopify::ProductSearch.new(catalogue.connection).call(params[:query], after: params[:after])
    end
  end
end
