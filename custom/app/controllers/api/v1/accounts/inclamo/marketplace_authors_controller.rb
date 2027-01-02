# frozen_string_literal: true

# Who writes for a shop on a marketplace that does not say on whose side the
# author of a message is (capability epicentr-order-comments): an administrator
# says of an author that he is the shop's own, or takes that back. It holds for
# all conversations of the shop and for what comes in from then on.
class Api::V1::Accounts::Inclamo::MarketplaceAuthorsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator
  include Api::V1::Accounts::Inclamo::MarketplaceAnswers

  require_administrator 'inclamo.marketplaces.errors.forbidden'

  # PUT .../marketplaces/connections/:id/authors: the author is that of a message
  # the platform has shown in one of the shop's dialogs.
  def update
    connection = connections.find(params[:id])
    authors = ::Inclamo::Marketplaces::Authors.new(connection)
    author = authors.of_message(params[:message_id].to_s) || raise(ActiveRecord::RecordNotFound)
    raise ::Inclamo::Marketplaces::Refusal.new(:field_missing, field: 'shop') unless [true, false].include?(params[:shop])

    authors.mark!(author, params[:shop])
    render json: { name: author.name || author.id, shop: params[:shop] }
  rescue ::Inclamo::Marketplaces::Refusal => e
    refuse(e, connection.platform)
  end
end
