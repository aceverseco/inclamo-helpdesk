# frozen_string_literal: true

# How the overlay's controllers answer a read that the agent's rights, the
# connection or the store did not allow. The refusal is named as order
# actions name it (OrderActionRunner.refusal_for): a store that could not be
# reached is a bad gateway, an agent without the role is forbidden, anything
# else cannot be processed.
module Api::V1::Accounts::Inclamo::StoreAnswers
  CATALOGUE_REFUSALS = { 'not_connected' => :not_found, 'connection_broken' => :conflict, 'missing_scope' => :unprocessable_entity }.freeze

  private

  # Renders what the block returns, or why there is nothing to render.
  def answer_from_store
    render json: yield
  rescue ::Inclamo::Shopify::Actions::Refused, ::Inclamo::Shopify::Error => e
    refused = ::Inclamo::Shopify::OrderActionRunner.refusal_for(e)
    status = if refused[:reason] then :bad_gateway
             elsif refused[:refusal] == 'not_allowed' then :forbidden
             else :unprocessable_entity
             end
    render json: { error: refused[:refusal], message: refused[:message], reason: refused[:reason] }.compact, status: status
  end

  # The same for a read of the store's products, which needs a working
  # connection with the scope for it. The block is given the catalogue.
  def answer_from_catalogue
    catalogue = ::Inclamo::Shopify::Catalogue.new(Current.account.id)
    return answer_from_store { yield catalogue } unless catalogue.error

    refusal = { error: catalogue.error, missing_scopes: catalogue.missing_scopes.presence }.compact
    render json: refusal, status: CATALOGUE_REFUSALS.fetch(catalogue.error)
  end
end
