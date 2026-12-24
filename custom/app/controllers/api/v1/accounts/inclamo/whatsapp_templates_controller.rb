# frozen_string_literal: true

# Message templates of the account's WhatsApp Cloud API numbers (Settings >
# Templates): creates one at Meta, deletes one and reads the list again. For
# administrators. A refusal has a code and words, Meta's own where it gave some.
class Api::V1::Accounts::Inclamo::WhatsappTemplatesController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator

  STATUSES = { 'not_found' => :not_found, 'duplicate_name' => :conflict, 'unavailable' => :bad_gateway }.freeze

  require_administrator 'inclamo.whatsapp_templates.errors.forbidden'
  # Not rescue_from: by then Chatwoot has reset the locale and the account.
  around_action :answer_refusals
  before_action :templates

  # POST .../whatsapp_templates { inbox_id, name, language, category, body, samples }
  def create
    draft = ::Inclamo::WhatsappCloud::TemplateDraft.new(**%i[name language category body samples].index_with { |key| params[key] })
    render json: { template: present(templates.create(draft)) }, status: :created
  end

  # DELETE .../whatsapp_templates { inbox_id, id, name }
  def destroy
    templates.delete(id: params[:id], name: params[:name])
    head :no_content
  end

  # POST .../whatsapp_templates/refresh { inbox_id }
  def refresh
    render json: { templates: templates.refresh.map { |one| present(one) } }
  end

  private

  def answer_refusals
    yield
  rescue ::Inclamo::WhatsappCloud::Templates::Refused => e
    Rails.logger.info("Inclamo: WhatsApp templates of inbox #{params[:inbox_id].to_s.to_i}: #{e.message}")
    render json: { error: e.code, message: e.words || I18n.t("inclamo.whatsapp_templates.errors.#{e.code}") },
           status: STATUSES.fetch(e.code, :unprocessable_entity)
  end

  def templates
    @templates ||= ::Inclamo::WhatsappCloud::Templates.new(channel)
  end

  def channel
    inbox = Current.account.inboxes.find_by(id: params[:inbox_id].to_s) || refuse!('not_found')
    inbox.channel.try(:provider) == 'whatsapp_cloud' ? inbox.channel : refuse!('not_whatsapp_cloud')
  end

  def refuse!(code)
    raise ::Inclamo::WhatsappCloud::Templates::Refused, code
  end

  def present(template)
    ::Inclamo::WhatsappCloud::Templates.present(template)
  end
end
