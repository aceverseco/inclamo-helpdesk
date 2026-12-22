# frozen_string_literal: true

# Where TikTok sends the browser of a TikTok account's owner after they
# authorized the app (capability social-comments), with the authorization code and
# the state the helpdesk gave the authorization address
# (Inclamo::Comments::Tiktok::ConnectState). A browser redirect, not an API: it
# ends in the account's Comments section, whose `tiktok` says what happened. The
# code is exchanged at most once, and only after the state was checked and used
# up. A state that is not this installation's names no account to go back to: a
# short page asks to start from the helpdesk instead.
class Inclamo::Comments::Tiktok::CallbacksController < ActionController::Base
  include Inclamo::AuthorizationReturn

  SECTION_PATH = '/app/accounts/%<account_id>d/comments'

  def show
    return page(:not_configured, :not_found) unless Inclamo::Comments.enabled?(Inclamo::Comments::TIKTOK)

    taken = take_state(Inclamo::Comments::Tiktok::ConnectState::STATE)
    account = Account.find_by(id: taken.account_id) unless taken.outcome == :invalid
    return page(:invalid_state, :bad_request) unless account

    back(account, outcome_of(account, taken))
  end

  private

  def outcome_of(account, taken)
    return 'expired' unless taken.valid?
    return 'forbidden' unless administrator(account, taken.user_id) && Inclamo::Comments.offered_to?(account.id, Inclamo::Comments::TIKTOK)
    # TikTok gives a reason in `error` when the owner declines.
    return 'denied' if params[:error].present? || auth_code.blank?

    Inclamo::Comments::Tiktok::Connect.call(account: account, auth_code: auth_code).outcome
  end

  # TikTok's pages call it `code` in one place and `auth_code` in another.
  def auth_code
    [params[:code], params[:auth_code]].find { |code| code.is_a?(String) && code.present? && code != 'null' }
  end

  def back(account, outcome)
    redirect_to "#{format(SECTION_PATH, account_id: account.id)}?#{{ tiktok: outcome }.to_query}"
  end

  def page(reason, status)
    plain_page('inclamo.comments.tiktok.callback', reason, status)
  end
end
