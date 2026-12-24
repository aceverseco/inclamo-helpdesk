# frozen_string_literal: true

# Connecting and disconnecting the store's TikTok accounts for their comments
# (capability social-comments). Administrators only. The accounts themselves are
# listed and switched with those of the other platforms (CommentAccountsController).
class Api::V1::Accounts::Inclamo::CommentTiktokController < Api::V1::Accounts::Inclamo::CommentsController
  include ::Inclamo::RequireAdministrator

  # Access can be given back also where the comments of TikTok are off.
  skip_before_action :require_comments, only: [:destroy]
  before_action -> { refuse_unless_administrator('inclamo.comments.errors.forbidden') }
  before_action :require_tiktok, except: [:destroy]

  # POST .../comments/tiktok/connect: the address of TikTok's authorization page,
  # with a state signed for this account and administrator. This browser gets the
  # cookie the callback asks for.
  def connect
    return refuse(:tiktok_encryption_missing) unless Chatwoot.encryption_configured?

    state = ::Inclamo::Comments::Tiktok::ConnectState::STATE
    issued = state.issue(account: Current.account, user: Current.user)
    cookies[state.cookie] = state.cookie_for(issued, secure: request.ssl?)
    render json: { authorize_url: ::Inclamo::Comments::Tiktok.authorize_url(state: issued.state) }
  end

  # DELETE .../comments/tiktok/accounts/:id: the authorization is given back to
  # TikTok and its tokens are erased; nothing is received, read or answered for the
  # account any more. Its conversations and its inbox stay, and Connect goes on in
  # them.
  def destroy
    record = ::Inclamo::CommentAccount.find_by!(account_id: Current.account.id, platform: ::Inclamo::Comments::TIKTOK, id: params[:id])
    ::Inclamo::Comments::Tiktok::Disconnect.call(record)
    render json: ::Inclamo::Comments::Presenter.account(record.reload)
  end

  private

  def require_tiktok
    refuse(:comments_off, :not_found) unless ::Inclamo::Comments.offered_to?(Current.account.id, ::Inclamo::Comments::TIKTOK)
  end
end
