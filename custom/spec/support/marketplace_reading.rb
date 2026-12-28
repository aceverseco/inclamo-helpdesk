# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_test_adapter')
require Rails.root.join('custom/spec/support/marketplace_filing')

# A shop on the test marketplace that is connected: `poll` is one reading of all
# its lists, as the job makes it.
RSpec.shared_context 'with a connected test shop' do
  include_context 'with the test marketplace'

  let(:shop) do
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test', started_at: 1.day.ago, connected_at: 1.day.ago)
  end
  let(:market) { test_market.dialogs }
  let(:orders) { shop.feeds.find_by!(key: 'orders') }
  let(:reviews) { shop.feeds.find_by!(key: 'reviews') }

  def poll(connection = shop, due_at: Time.current)
    Inclamo::Marketplaces::Poll.call(connection.id, connection.feeds.ids, due_at)
  end

  # The shop as it is after its first reading, with nothing in it.
  def read_before
    poll
    test_market.calls.clear
    travel(1.minute)
  end

  def dialog(id)
    shop.threads.find_by(external_id: id)
  end

  def calls(kind = nil)
    kind ? test_market.calls.select { |call| call.first == kind } : test_market.calls
  end
end

# The same shop for the specs of the reading alone, where a stand-in files what
# is read.
RSpec.shared_context 'with a shop that is read' do
  include_context 'with a connected test shop'
  include_context 'with messages filed'
end
