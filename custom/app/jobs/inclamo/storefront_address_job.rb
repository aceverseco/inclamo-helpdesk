# frozen_string_literal: true

# Once a day, the storefront inbox of every store the app provisioned follows
# the store's primary domain (Inclamo::Provisioning::StorefrontReading), one
# job per store. The jobs are spread over an hour, so neither Shopify nor the
# store app, which gives the keys, is asked for all stores at once. With the
# id of a store's row, only that store's. Suspended and erased stores, and
# those without a storefront inbox or a working connection, are not asked for.
class Inclamo::StorefrontAddressJob < ApplicationJob
  queue_as :scheduled_jobs

  SPREAD = 1.hour

  def perform(row_id = nil)
    return start_each if row_id.nil?

    row = Inclamo::ProvisionedAccount.find_by(id: row_id)
    return unless row&.account_id

    account_id = row.account_id
    result = Inclamo::Provisioning::StorefrontReading.new(row).call
    Rails.logger.info("[inclamo storefront address] account #{account_id}: #{[result.outcome, result.reason].compact.join(' ')}")
  end

  private

  def start_each
    ids = Inclamo::ProvisionedAccount.with_storefront_chat.store_connected.order(:id).pluck(:id)
    ids.each_with_index { |id, index| self.class.set(wait: SPREAD * index / ids.size).perform_later(id) }
  end
end
