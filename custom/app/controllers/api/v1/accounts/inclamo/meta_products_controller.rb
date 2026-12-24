# frozen_string_literal: true

# The store's catalogue, searched for a product to bind to a published post
# or Reel (capability meta-post-bindings): the search of a conversation's
# dialogs (ProductsController) for a member who works with the source, whether
# or not anyone has written about the post yet.
class Api::V1::Accounts::Inclamo::MetaProductsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaAnswers
  include Api::V1::Accounts::Inclamo::StoreAnswers

  before_action :chosen_source

  # GET .../meta/products?source=&query=&after=
  def index
    answer_from_catalogue do |catalogue|
      ::Inclamo::Shopify::ProductSearch.new(catalogue.connection).call(params[:query], after: params[:after])
    end
  end
end
