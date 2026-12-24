# frozen_string_literal: true

# The gallery of published posts and Reels of the Facebook Pages and
# Instagram accounts a member works with (capability meta-post-bindings).
# Reading it changes nothing here or at Meta.
class Api::V1::Accounts::Inclamo::MetaPublicationsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaAnswers

  # GET .../meta/publications?source=&binding=&query=&fresh=1
  def index
    render json: gallery
  end

  # POST .../meta/publications/more { cursor, source, binding, query }
  # The cursor is in the body: it holds one of Meta's own for every list being
  # read, up to 700 characters each, and with several Pages it is longer than
  # the address of a request may be.
  def more
    render json: gallery(**progress)
  end

  private

  def gallery(**progress)
    chosen = params[:source].present? ? [chosen_source] : sources
    ::Inclamo::Meta::Gallery.new(
      account_id: Current.account.id, sources: sources, chosen: chosen, kind: kind, query: params[:query],
      fresh: params[:fresh].to_s == '1', **progress
    ).call
  end

  def kind
    asked = params[:binding].presence || 'all'
    ::Inclamo::Meta::PublicationFilter::KINDS.include?(asked) ? asked : refuse!(:invalid_filter)
  end

  # Where the previous answer stopped.
  def progress
    ::Inclamo::Meta::Cursor.load(params[:cursor])
  rescue ::Inclamo::Meta::Cursor::Invalid
    refuse!(:invalid_cursor)
  end
end
