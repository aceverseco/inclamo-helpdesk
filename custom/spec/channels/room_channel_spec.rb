# frozen_string_literal: true

require 'rails_helper'

# A live connection opened with the key of a user who never confirmed the
# email, while the store app's request makes that user safe
# (Inclamo::Provisioning::Claim::ChannelGuard).
RSpec.describe RoomChannel, type: :channel do
  let(:account) { create(:account) }
  let!(:user) { create(:user, account: account, role: :administrator, skip_confirmation: false) }
  let!(:key) { user.pubsub_token }

  before { stub_connection }

  it 'is refused, with no stream of the account the user has by then' do
    store = create(:account)
    allow(User).to receive(:find_by!).and_wrap_original do |original, *args|
      original.call(*args).tap do
        Inclamo::Provisioning::Claim.new(User.find(user.id)).call
        create(:account_user, user: User.find(user.id), account: store, role: :administrator)
      end
    end

    subscribe(user_id: user.id, pubsub_token: key, account_id: store.id)

    expect(User.find(user.id)).to be_confirmed
    expect(subscription).to be_rejected
    expect(subscription.streams).to be_empty
  end

  it 'is opened as before when nobody was made safe meanwhile' do
    subscribe(user_id: user.id, pubsub_token: key, account_id: account.id)

    expect(subscription).to be_confirmed
    expect(subscription.streams).to contain_exactly(key, "account_#{account.id}")
  end
end
