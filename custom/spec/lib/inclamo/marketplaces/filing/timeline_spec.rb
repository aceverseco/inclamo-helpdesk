# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_dialogs')

# The order of a dialog's messages and the time each is shown at.
RSpec.describe Inclamo::Marketplaces::Filing::Timeline do
  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:thread) { create(:inclamo_marketplace_thread) }
  let(:conversation) { create(:conversation, account: thread.connection.account) }

  def message(id, written_at)
    Inclamo::Marketplaces::Values::RemoteMessage.new(external_id: id, author: :buyer, text: id, label: nil, files: [], written_at: written_at,
                                                     edited_at: nil, delivery: nil, reason: nil, subject: nil)
  end

  def filed(id, shown_at)
    line = create(:message, conversation: conversation, account: conversation.account, inbox: conversation.inbox, created_at: shown_at)
    create(:inclamo_marketplace_message_key, thread: thread, external_id: id, chatwoot_message_id: line.id)
  end

  # { id => milliseconds after `now` }, in the order they are shown.
  def shown(*messages)
    keys = thread.message_keys.index_by(&:external_id)
    described_class.new(messages, keys, now).entries.map { |entry| [entry.external_id, ((entry.at - now) * 1000).round(3).to_f] }
  end

  it "is the platform's" do
    expect(shown(message('b', now - 1), message('a', now - 5), message('c', now))).to eq([['a', -5000.0], ['b', -1000.0], ['c', 0.0]])
  end

  it "keeps the platform's order within one second" do
    second = now - 10

    expect(shown(*%w[a b c].map { |id| message(id, second) }, message('d', now - 9)))
      .to eq([['a', -10_000.0], ['b', -9999.0], ['c', -9998.0], ['d', -9000.0]])
  end

  it 'puts what comes later before, between and after what is shown already' do
    second = now - 10
    filed('b', second)
    filed('d', second + 0.001)

    expect(shown(*%w[a b c d e].map { |id| message(id, second) }))
      .to eq([['a', -10_001.0], ['b', -10_000.0], ['c', -9999.5], ['d', -9999.0], ['e', -9998.0]])
  end

  it 'has nothing of the future and nothing without a time, and what is shown stays where it is' do
    messages = [message('old', now - 5), message('none', nil), message('ahead', now + 1.year), message('first', Time.zone.at(0))]
    expect(shown(*messages)).to eq([['old', -5000.0], ['none', 0.0], ['ahead', 1.0], ['first', 2.0]])

    filed('none', now - 2)
    expect(shown(*messages)).to eq([['old', -5000.0], ['none', -2000.0], ['ahead', 0.0], ['first', 1.0]])
  end

  it 'takes a message once that the platform shows twice' do
    expect(shown(message('a', now), message('a', now)).size).to eq(1)
  end
end
