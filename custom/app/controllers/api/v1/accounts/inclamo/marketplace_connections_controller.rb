# frozen_string_literal: true

# The account's shops on marketplaces (capability marketplace-connection):
# administrators list them, connect one with a key of its platform, give it
# another key and disconnect it. A shop of a platform with a sign-in is
# connected through MarketplaceAuthorizationsController. No answer carries a key
# or a part of one.
class Api::V1::Accounts::Inclamo::MarketplaceConnectionsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator
  include Api::V1::Accounts::Inclamo::MarketplaceAnswers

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
        credential_fields: adapter.credential_fields.map { |field| field.to_h.slice(:name, :kind, :secret, :required) } }.merge(countries(adapter))
    end
  end

  # Where a seller can sign in, for a platform with a sign-in.
  def countries(adapter)
    adapter.oauth? ? { countries: adapter.countries.map(&:to_h) } : {}
  end

  # `adapter` is nil for a platform this version does not know.
  def present(record)
    adapter = ::Inclamo::Marketplaces.adapter_class(record.platform)
    {
      id: record.id, platform: record.platform, title: adapter&.title || record.platform, name: record.name,
      country: record.country, status: record.status, **trouble(record), sites: sites(record, adapter), counterpart: adapter&.counterpart,
      inbox_id: record.inbox_id, inbox_name: record.inbox&.name, **key_day(record, adapter),
      connected_at: record.connected_at, disconnected_at: record.disconnected_at, last_success_at: record.last_success_at
    }
  end

  # While the platform takes no request at all, nothing else can be known.
  def trouble(record)
    ends_at = record.shut_out_until
    if ends_at
      return { problem: 'address_blocked', problem_at: nil, problem_until: ends_at, problem_right: nil, problem_dialog: nil, problem_site: nil }
    end

    { problem: record.problem, problem_at: record.problem_at, problem_until: nil, problem_right: missing_right(record),
      problem_dialog: record.problem_conversation&.display_id, problem_site: record.problem_site }
  end

  # How each site is read that the key of a connected shop opens, for a platform
  # with more than one.
  def sites(record, adapter)
    return [] unless adapter && record.connected?

    feeds = record.feeds.index_by(&:key)
    adapter.several_sites.map do |site|
      feed = feeds[site]
      { key: site, title: adapter.title(site), state: feed&.state || 'not_read', since: feed&.problem_at }
    end
  end

  # The end of a token a platform renews by itself is no concern of the
  # administrator's: only a day he can enter is shown.
  def key_day(record, adapter)
    entered = adapter&.credential_fields&.any? { |field| field.kind == :date }
    { credential_expires_on: (record.credential_expires_on if entered), key_ends_in_days: (record.key_ends_in_days if entered) }
  end

  def missing_right(record)
    right = record.missing_right
    right_name(record.platform, right) if right
  end
end
