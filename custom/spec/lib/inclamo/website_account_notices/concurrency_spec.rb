# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')
require Rails.root.join('custom/spec/support/at_once')

# Two workers at the same moment, each with a database connection of its own.
# What they see has to be committed, so the examples run outside a transaction
# and remove what they made.
RSpec.describe 'Two runs that tell the store app at once' do # rubocop:disable RSpec/DescribeClass
  include_context 'with the app told of website accounts'

  self.use_transactional_tests = false

  let!(:accounts) { Array.new(3) { website_account(website_url: nil) } }

  after do
    Inclamo::WebsiteAccountNotice.delete_all
    Inclamo::ProvisioningEvent.where(account_id: accounts.map(&:id)).delete_all
    Account.where(id: accounts.map(&:id)).delete_all
  end

  it 'have one request under way for one account' do
    busy = Hash.new(0)
    most = Hash.new(0)
    lock = Mutex.new
    stub_app do |id, body|
      lock.synchronize { most[id] = [most[id], busy[id] += 1].max }
      # Longer than the other worker needs to come to the same account.
      sleep 0.05
      lock.synchronize { busy[id] -= 1 }
      confirmation(id, body['state'])
    end

    together(-> { run }, -> { run })

    expect(said.map(&:first)).to match_array(accounts.map(&:id))
    expect(most.values).to eq([1, 1, 1])
    expect(Inclamo::WebsiteAccountNotice.pluck(:confirmed_state, :attempts)).to eq([['active', 0]] * 3)
  end

  it 'make one notice for one account' do
    together(-> { Inclamo::WebsiteAccountNotice.make_missing }, -> { Inclamo::WebsiteAccountNotice.make_missing })

    expect(Inclamo::WebsiteAccountNotice.pluck(:account_id)).to match_array(accounts.map(&:id))
  end

  it 'give a notice to one of them only' do
    Inclamo::WebsiteAccountNotice.make_missing
    id = Inclamo::WebsiteAccountNotice.minimum(:id)

    take = -> { Inclamo::WebsiteAccountNotice.hold(id) }
    held = together(take, take, take, take)

    expect(held.compact.size).to eq(1)
  end
end
