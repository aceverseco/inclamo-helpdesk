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
    adapter = ::Inclamo::Marketplaces.adapter_class(platform)
    sentence = sentence_of(refusal.code, adapter)
    words = { platform: adapter&.title_for(sentence, I18n.locale), days: adapter&.key_days }
    words[:right] = right_name(platform, refusal.right) if refusal.code == :right_missing
    words[:field] = I18n.t("inclamo.marketplaces.fields.#{refusal.field}", default: refusal.field) if refusal.field
    render json: { error: refusal.code, message: I18n.interpolate(sentence, words),
                   right: words[:right], field: refusal.field, days: (words[:days] if refusal.code == :day_impossible) }.compact,
           status: refusal.code == :no_answer ? :bad_gateway : :unprocessable_entity
  end

  # In the platform's own words where it has them, as on the settings page.
  def sentence_of(code, adapter)
    common = :"inclamo.marketplaces.errors.#{code}"
    adapter ? I18n.t("inclamo.marketplaces.platforms.#{adapter.key}.errors.#{code}", default: common) : I18n.t(common)
  end

  # The right as the platform's cabinet calls it.
  def right_name(platform, right)
    I18n.t("inclamo.marketplaces.rights.#{platform}.#{right || 'other'}", default: :'inclamo.marketplaces.rights.other')
  end
end
