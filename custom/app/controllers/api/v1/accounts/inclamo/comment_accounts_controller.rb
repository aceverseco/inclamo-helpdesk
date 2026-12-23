# frozen_string_literal: true

# The account's Pages, Instagram and TikTok accounts with comments, what the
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
      platforms: ::Inclamo::Comments.platforms, permissions: ::Inclamo::Comments.permissions_for(Current.account.id), connectable: connectable,
      accounts: comment_accounts.includes(:inbox, :direct_inbox).order(:platform, :name, :id).map { |record| ::Inclamo::Comments::Presenter.account(record) }
    }
  end

  # PATCH .../comments/accounts/:id {"enabled": false} and, for a platform without
  # private messages, {"where_to_buy": "basket"}; one of them or both.
  def update
    return refuse(:switch_missing) unless [true, false].include?(params[:enabled]) || (params.key?(:where_to_buy) && !params.key?(:enabled))
    return refuse(:where_to_buy_unknown) unless where_to_buy_known?

    @record.update!(where_to_buy: params[:where_to_buy]) if params.key?(:where_to_buy)
    ::Inclamo::Comments::Connections.switch(@record, params[:enabled]) if params.key?(:enabled)
    render json: ::Inclamo::Comments::Presenter.account(@record)
  end

  # POST .../comments/accounts/:id/recheck: asks the platform again now.
  def recheck
    render json: ::Inclamo::Comments::Presenter.account(::Inclamo::Comments::Connections.recheck(@record))
  end

  private

  # The platforms whose accounts the member connects in the section itself: a Page
  # is connected in the settings of the inboxes.
  def connectable
    Current.account_user&.administrator? ? ::Inclamo::Comments.platforms & [::Inclamo::Comments::TIKTOK] : []
  end

  def where_to_buy_known?
    return true unless params.key?(:where_to_buy)

    !@record.platform_rules.offers?(:private_message) && [nil, *::Inclamo::CommentAccount::WHERE_TO_BUY].include?(params[:where_to_buy])
  end

  def find_record
    @record = comment_accounts.find(params[:id])
  end
end
