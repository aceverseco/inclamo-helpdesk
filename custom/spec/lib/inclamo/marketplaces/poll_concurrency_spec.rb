# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/marketplace_reading')

# Two workers at one shop, each with a database connection of its own. The lock
# of a reading may have ended while its worker still works, so it is not what
# this rests on: here each worker has a Redis of its own and sees none.
RSpec.describe Inclamo::Marketplaces::Poll do
  self.use_transactional_tests = false

  include_context 'with a shop that is read'

  before { shop.feeds.update_all(next_poll_at: nil) }

  after do
    account = shop.account
    Message.where(account_id: account.id).delete_all
    Conversation.where(account_id: account.id).delete_all
    ContactInbox.where(inbox_id: shop.inbox_id).delete_all
    Contact.where(account_id: account.id).delete_all
    Inclamo::MarketplaceConnection.where(account_id: account.id).delete_all
    remove_account(account)
  end

  def listing(row, page)
    connection = Inclamo::MarketplaceConnection.find(shop.id)
    Inclamo::Marketplaces::Listing.new(connection, connection.feeds.find(row.id), page, {})
  end

  it 'file every message once' do
    allow(Redis::Alfred).to receive(:set).and_return(true)
    6.times { |n| market.write("101:#{n}", "Text #{n}") }

    together(-> { poll }, -> { poll })
    poll(due_at: 1.minute.from_now)

    expect(filed(shop)).to match_array(Array.new(6) { |n| "Text #{n}" })
    expect(shop.threads.count).to eq(6)
    expect(shop.threads.waiting).to be_empty
  end

  it 'write one page after the other' do
    market.write('101:7')
    page = market.page('orders', nil)
    first, second = Array.new(2) { listing(orders, page) }

    waited, *written = one_held(first, :known, -> { first.write! }, -> { second.write! })

    expect(waited).to be(true)
    expect(written).to eq([true, true])
    expect(shop.threads.count).to eq(1)
  end

  it 'lose nothing where one marks a dialog as read by what the other has seen meanwhile' do
    allow(Redis::Alfred).to receive(:set).and_return(true)
    market.in_lists = true
    market.write('101:7', 'One')
    poll
    market.write('101:7', 'Two')

    # The first has read the list. The second reads it too, and is stopped before
    # it files what it has seen.
    one_held(Inclamo::Marketplaces::ShopNumber, :settle!, -> { poll(due_at: 1.minute.from_now) }, lambda {
      market.write('101:7', 'Three')
      listing(orders, market.page('orders', orders.reload.cursor)).write!
    })
    poll(due_at: 1.minute.from_now)

    expect(filed(shop)).to contain_exactly('One', 'Two', 'Three')
    expect(shop.threads.waiting).to be_empty
  end

  it 'hand out a list once' do
    queued = Queue.new
    allow(Inclamo::Marketplaces::PollJob).to receive(:perform_later) { |_id, feeds, _due| feeds.each { |feed| queued << feed } }

    together(*Array.new(4) { -> { Inclamo::Marketplaces::Dispatch.call } })

    expect(Array.new(queued.size) { queued.pop }).to match_array(shop.feeds.ids)
  end
end
