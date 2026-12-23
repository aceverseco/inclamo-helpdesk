# frozen_string_literal: true

# The gallery of published posts and Reels of the Facebook Pages and
# Instagram accounts a member works with (capability meta-post-bindings).
# Reading it changes nothing here or at Meta.
class Api::V1::Accounts::Inclamo::MetaPublicationsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaAnswers

  # GET .../meta/publications?source=&binding=&query=&cursor=&fresh=1
  def index
    chosen = params[:source].present? ? [chosen_source] : sources
    render json: ::Inclamo::Meta::Gallery.new(
      account_id: Current.account.id, sources: sources, chosen: chosen, kind: kind, query: params[:query],
      fresh: params[:fresh] == '1', **progress
    ).call
  end

  private

  def kind
    asked = params[:binding].presence || 'all'
    ::Inclamo::Meta::PublicationFilter::KINDS.include?(asked) ? asked : refuse!(:invalid_filter)
  end

  # Where the previous answer stopped; nothing for the first one.
  def progress
    params[:cursor].present? ? ::Inclamo::Meta::Cursor.load(params[:cursor]) : {}
  rescue ::Inclamo::Meta::Cursor::Invalid
    refuse!(:invalid_cursor)
  end
end
