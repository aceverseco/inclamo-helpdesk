# frozen_string_literal: true

# The account's Facebook Pages and Instagram accounts with comments, what the
# account may use, and the store's switch of each (capability social-comments).
# Every member may list them; only administrators change them. The two calls
# that change ask the platform before they answer
# (Inclamo::Comments::Connections).
class Api::V1::Accounts::Inclamo::CommentAccountsController < Api::V1::Accounts::Inclamo::CommentsController
  include ::Inclamo::RequireAdministrator

  before_action -> { refuse_unless_administrator('inclamo.comments.errors.forbidden') }, except: [:index]
  before_action :find_record, except: [:index]

  # GET .../comments/accounts
  def index
    render json: {
      platforms: ::Inclamo::Comments.platforms, permissions: ::Inclamo::Comments.permissions_for(Current.account.id),
      accounts: comment_accounts.includes(:inbox, :direct_inbox).order(:platform, :name, :id).map { |record| ::Inclamo::Comments::Presenter.account(record) }
    }
  end

  # PATCH .../comments/accounts/:id {"enabled": false}
  def update
    enabled = params[:enabled]
    return refuse(:switch_missing) unless [true, false].include?(enabled)

    render json: ::Inclamo::Comments::Presenter.account(::Inclamo::Comments::Connections.switch(@record, enabled))
  end

  # POST .../comments/accounts/:id/recheck: asks the platform again now.
  def recheck
    render json: ::Inclamo::Comments::Presenter.account(::Inclamo::Comments::Connections.recheck(@record))
  end

  private

  def find_record
    @record = comment_accounts.find(params[:id])
  end
end
