# frozen_string_literal: true

# What a private message with a product is sent with, for the person to read and
# change first (capability social-comments): the product as it is on sale now,
# a text with its title and price, and its address, which the helpdesk adds
# itself. Nothing is sent or stored.
class Api::V1::Accounts::Inclamo::CommentMessageDraftsController < Api::V1::Accounts::Inclamo::CommentsController
  # GET .../comments/items/:comment_id/private_message/draft?product_id=
  def show
    comment = find_comment!(params[:comment_id])
    render json: ::Inclamo::Comments::ProductOffer.find(Current.account, params[:product_id]).draft(comment.platform_rules)
  end
end
