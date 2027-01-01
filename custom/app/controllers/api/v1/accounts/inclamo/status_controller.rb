# frozen_string_literal: true

# Tells a signed-in member of the account that the overlay is present, which
# versions it runs, whether the account is offered comments, whether it was made
# for a website and whether it is one without a store. The dashboard uses it to
# decide whether to show the overlay's sections.
class Api::V1::Accounts::Inclamo::StatusController < Api::V1::Accounts::BaseController
  def show
    render json: {
      overlay_version: ::Inclamo::Overlay.version,
      chatwoot_version: ::Inclamo::Overlay.chatwoot_version,
      migrations_pending: ::Inclamo::Overlay::Migrations.pending?,
      meta_comments: ::Inclamo::Meta::Comments.offered_to?(Current.account.id),
      website_account: ::Inclamo::HelpCenterDoor.of_a_website?(Current.account),
      without_store: ::Inclamo::WithoutStore.account?(Current.account.id)
    }
  end
end
