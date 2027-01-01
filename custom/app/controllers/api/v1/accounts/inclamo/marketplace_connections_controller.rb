# frozen_string_literal: true

# The account's shops on marketplaces (capability marketplace-connection):
# administrators list them, connect one with a key of its platform, give it
# another key and disconnect it. No answer carries a key or a part of one.
class Api::V1::Accounts::Inclamo::MarketplaceConnectionsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator

  require_administrator 'inclamo.marketplaces.errors.forbidden'

  # GET .../marketplaces/connections: the platforms with the form of each, and
  # every shop the account connected, the disconnected ones last.
  def index
    records = connections.includes(:inbox).order(:id).to_a
    render json: {
      encryption_configured: Chatwoot.encryption_configured?,
      platforms: platforms(records),
      connections: records.sort_by { |record| [record.disconnected? ? 1 : 0, record.id] }.map { |record| present(record) }
    }
  end

  # POST .../marketplaces/connections: the platform is asked with the key, and
  # only a key it takes makes the connection and its inbox.
  def create
    record = ::Inclamo::Marketplaces::Connect.call(account: Current.account, platform: params[:platform], name: params[:name],
                                                   credentials: credentials, expires_on: params[:credential_expires_on])
    render json: present(record), status: :created
  rescue ::Inclamo::Marketplaces::Refusal => e
    refuse(e, params[:platform])
  end

  # PUT .../marketplaces/connections/:id/credentials: another key of the same
  # shop, or without a key only the day a connected shop's key ends.
  def replace_credentials
    record = connection
    record = ::Inclamo::Marketplaces::ReplaceCredentials.call(connection: record, credentials: credentials,
                                                              expires_on: params[:credential_expires_on],
                                                              day_given: params.key?(:credential_expires_on))
    render json: present(record)
  rescue ::Inclamo::Marketplaces::Refusal => e
    refuse(e, record.platform)
  end

  # DELETE .../marketplaces/connections/:id: the key is erased, the inbox and
  # its conversations stay. Asked again, it changes nothing.
  def destroy
    connection.disconnect!
    head :no_content
  end

  private

  def connections
    ::Inclamo::MarketplaceConnection.where(account_id: Current.account.id)
  end

  def connection
    connections.find(params[:id])
  end

  # The fields of the platform's form as text. Which of them the form has is
  # checked by EnteredKey.
  def credentials
    given = params[:credentials]
    given.is_a?(ActionController::Parameters) ? given.to_unsafe_h.transform_values(&:to_s) : {}
  end

  # What is offered here, and what the account's shops still use though it is
  # offered no more: their keys can be replaced.
  def platforms(records)
    offered = ::Inclamo::Marketplaces.offered
    (::Inclamo::Marketplaces.keys & (offered + records.map(&:platform))).map do |key|
      adapter = ::Inclamo::Marketplaces.adapter_class(key)
      { key: key, title: adapter.title, offered: offered.include?(key), counterpart: adapter.counterpart, oauth: adapter.oauth?,
        credential_fields: adapter.credential_fields.map { |field| field.to_h.slice(:name, :kind, :secret, :required) } }
    end
  end

  # `adapter` is nil for a platform this version does not know.
  def present(record)
    adapter = ::Inclamo::Marketplaces.adapter_class(record.platform)
    {
      id: record.id, platform: record.platform, title: adapter&.title || record.platform, name: record.name,
      status: record.status, problem: record.problem, problem_at: record.problem_at, counterpart: adapter&.counterpart,
      inbox_id: record.inbox_id, inbox_name: record.inbox&.name, credential_expires_on: entered_day(record, adapter),
      connected_at: record.connected_at, disconnected_at: record.disconnected_at, last_success_at: record.last_success_at
    }
  end

  # The end of a token a platform renews by itself is no concern of the
  # administrator's: only a day he can enter is shown.
  def entered_day(record, adapter)
    record.credential_expires_on if adapter&.credential_fields&.any? { |field| field.kind == :date }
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
