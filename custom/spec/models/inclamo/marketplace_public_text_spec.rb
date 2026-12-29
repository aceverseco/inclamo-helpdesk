# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::MarketplacePublicText do
  let(:connection) { create(:inclamo_marketplace_connection) }
  let(:question) { create(:inclamo_marketplace_thread, :question, connection: connection) }

  def text(*traits, **)
    create(:inclamo_marketplace_public_text, *traits, thread: question, **)
  end

  it 'keeps a text of the platform once in its entry, and any number of answers it has not named' do
    text(external_id: '7')
    2.times { text(:unnamed) }

    expect { described_class.transaction(requires_new: true) { text(external_id: '7') } }.to raise_error(ActiveRecord::RecordNotUnique)
    other = create(:inclamo_marketplace_thread, :question, connection: connection)
    expect(create(:inclamo_marketplace_public_text, thread: other, external_id: '7')).to be_persisted
  end

  it 'keeps one press of the button once in its entry' do
    text(:unnamed, operation_id: 'press')

    expect { described_class.transaction(requires_new: true) { text(:unnamed, operation_id: 'press') } }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'goes with the shop, and stays without the teammate who wrote it' do
    teammate = create(:user)
    answer = text(:unnamed, user: teammate)

    teammate.destroy!
    expect(answer.reload.user_id).to be_nil

    Inclamo::MarketplaceConnection.where(id: connection.id).delete_all
    expect(described_class.exists?(answer.id)).to be(false)
  end

  it 'waits for an answer with any words of a buyer that everybody can read' do
    asking = [text(text: 'Is it warm?'), text(text: nil, details: { 'advantages' => 'Bright' })]
    not_asking = [text(text: nil, details: { 'mark' => 5 }), text(text: ''), text(state: 'in_review'), text(state: 'blocked'),
                  text(erased_at: Time.current), text(:of_shop)]

    expect(described_class.asking.where(thread: question)).to match_array(asking)
    expect([asking.all?(&:asking?), not_asking.none?(&:asking?)]).to eq([true, true])
  end

  describe '#missed!' do
    it 'takes an answer for blocked when the list lacks it twice in a row' do
      answer = text(:of_shop, state: 'in_review', check_at: 1.hour.from_now)

      answer.missed!
      expect(answer).to have_attributes(state: 'in_review', reason: 'missed')
      answer.missed!
      expect(answer).to have_attributes(state: 'blocked', reason: 'gone', check_at: nil)
    end

    it 'lets one that was just given have its time to come into the list' do
      fresh = text(:of_shop, state: 'in_review', reason: 'unlisted', checks: 3)
      old = text(:of_shop, state: 'in_review', reason: 'unlisted', checks: 4)

      [fresh, old].each(&:missed!)

      expect([fresh, old].map(&:reason)).to eq(%w[unlisted missed])
    end
  end

  it 'prints neither what was written nor who wrote it' do
    expect(text.inspect).not_to match(/warm|Pat/)
  end
end
