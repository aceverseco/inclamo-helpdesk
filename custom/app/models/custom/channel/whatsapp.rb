# frozen_string_literal: true

# A WhatsApp number whose secrets are encrypted in the database and shown to
# nobody, and which is only connected when it can work here: Meta signs its
# events with a secret we know, and it is not used in the WhatsApp Business app.
# Prepended to Channel::Whatsapp through the extension hook Chatwoot calls at
# the end of the model, so it covers every way a number is connected.
module Custom::Channel::Whatsapp
  extend ActiveSupport::Concern

  prepended do
    include Inclamo::WhatsappCloud::TemplateSync::OfChannel

    attribute :provider_config, Inclamo::WhatsappCloud::ProviderConfigType.new
    # What `inspect` prints ends up in logs and error reports.
    self.filter_attributes += [:provider_config, :business_management_token]
  end

  # What the dashboard may see of the configuration.
  def provider_config_for_dashboard
    Inclamo::WhatsappCloud::Secrets.hide(provider_config)
  end

  def serializable_hash(options = nil)
    super.tap { |shown| shown['provider_config'] = provider_config_for_dashboard if shown.key?('provider_config') }
  end

  private

  # Chatwoot asks Meta whether the token and the number belong together, with
  # the token in the address, where a character that no address can hold raises.
  def validate_provider_config
    return super unless provider == 'whatsapp_cloud'
    return errors.add(:provider_config, 'Invalid Credentials') unless inclamo_sendable_token?

    super
    inclamo_check_connection if errors.empty?
  rescue URI::InvalidURIError
    errors.add(:provider_config, 'Invalid Credentials')
  rescue Inclamo::WhatsappCloud::SetupError => e
    errors.add(:base, e.code, message: e.message)
  end

  # Meta's tokens are plain letters and digits. A missing one is Chatwoot's to refuse.
  def inclamo_sendable_token?
    token = provider_config['api_key']
    token.blank? || token.to_s.match?(/\A[!-~]+\z/)
  end

  # Only what this save changes is checked: a number that is connected stays so.
  def inclamo_check_connection
    before = new_record? || provider_changed? ? {} : provider_config_was.to_h
    token = provider_config['api_key']
    number = provider_config['phone_number_id']
    Inclamo::WhatsappCloud::Coexistence.refuse!(number, token) if number != before['phone_number_id']

    secrets = ['api_key', *Inclamo::WhatsappCloud::Secrets::APP_SECRET_KEYS]
    changed = provider_config.values_at(*secrets) != before.values_at(*secrets)
    inclamo_settle_app_secret(before) if changed && !inclamo_signed_up?(before)
  end

  # The token of Embedded Signup is of the installation's own app, whatever
  # secret the number had before. A new secret is proved there too.
  def inclamo_signed_up?(before)
    keys = Inclamo::WhatsappCloud::Secrets::APP_SECRET_KEYS
    provider_config['source'] == Inclamo::WhatsappCloud::Secrets::EMBEDDED_SIGNUP && provider_config.values_at(*keys) == before.values_at(*keys)
  end

  # Who signs the number's events from now on. A number connected before, for
  # which no secret is known yet, may still get a new token without one.
  def inclamo_settle_app_secret(before)
    given = provider_config.values_at(*Inclamo::WhatsappCloud::Secrets::APP_SECRET_KEYS)
    owner = Inclamo::WhatsappCloud::AppSecret.owner!(provider_config['api_key'], given)
    if owner == Inclamo::WhatsappCloud::AppSecret::INSTALLATION
      provider_config[Inclamo::WhatsappCloud::Secrets::APP_SECRET_OWNER] = owner
    else
      provider_config.delete(Inclamo::WhatsappCloud::Secrets::APP_SECRET_OWNER)
    end
  rescue Inclamo::WhatsappCloud::SetupError => e
    raise unless e.code == :app_secret_required && before.present? && !Inclamo::WhatsappCloud::Secrets.signed?(before)
  end
end
