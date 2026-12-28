# frozen_string_literal: true

# Connecting a shop of a platform with a sign-in (capability olx-connection):
# administrators get the address of the platform's own page, where the seller
# signs in and allows the access. The platform sends the browser back to
# Inclamo::Marketplaces::CallbacksController.
class Api::V1::Accounts::Inclamo::MarketplaceAuthorizationsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator
  include Api::V1::Accounts::Inclamo::MarketplaceAnswers

  require_administrator 'inclamo.marketplaces.errors.forbidden'

  # POST .../marketplaces/authorizations: `connection_id` is the shop that signs
  # in again. This browser gets the cookie the return asks for.
  def create
    platform = params[:platform].to_s
    connection = connections.find_by!(id: params[:connection_id].to_s, platform: platform) if params[:connection_id].present?
    started = ::Inclamo::Marketplaces::SignIn.start(account: Current.account, user: Current.user, platform: platform,
                                                    country: params[:country], connection: connection)
    keep_in_this_browser(started.browser_token, platform)
    render json: { authorize_url: started.authorize_url }
  rescue ::Inclamo::Marketplaces::Refusal => e
    refuse(e, platform)
  end

  private

  def keep_in_this_browser(token, platform)
    state = ::Inclamo::Marketplaces::AuthorizationState
    cookies[state::COOKIE] = { value: token, path: state.cookie_path(platform), httponly: true, same_site: :lax,
                               secure: request.ssl?, expires: state::LIFETIME.from_now }
  end
end
