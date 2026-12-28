# frozen_string_literal: true

# What the calls for an account's shops on marketplaces share (capability
# marketplace-connection): the shops they may see, and how a refusal is worded.
module Api::V1::Accounts::Inclamo::MarketplaceAnswers
  private

  def connections
    ::Inclamo::MarketplaceConnection.where(account_id: Current.account.id)
  end

  # Called inside the action, where the account's language is still set.
  def refuse(refusal, platform)
    words = { platform: ::Inclamo::Marketplaces.adapter_class(platform)&.title }
    words[:right] = right_name(platform, refusal.right) if refusal.code == :right_missing
    words[:field] = I18n.t("inclamo.marketplaces.fields.#{refusal.field}", default: refusal.field) if refusal.field
    render json: { error: refusal.code, message: I18n.t("inclamo.marketplaces.errors.#{refusal.code}", **words),
                   right: words[:right], field: refusal.field }.compact,
           status: refusal.code == :no_answer ? :bad_gateway : :unprocessable_entity
  end

  # The right as the platform's cabinet calls it.
  def right_name(platform, right)
    I18n.t("inclamo.marketplaces.rights.#{platform}.#{right || 'other'}", default: :'inclamo.marketplaces.rights.other')
  end
end
