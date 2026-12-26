# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')
require Rails.root.join('custom/spec/support/ai_service_stubs')

RSpec.describe Inclamo::Meta::Comments do
  include AiServiceStubs

  def offered(accounts)
    with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: accounts) do
      [described_class.any_offered?, described_class.offered_to?(12), described_class.offered_to?(1)]
    end
  end

  it 'offers comments to the accounts the installation names, or to all, and to none by default' do
    expect(offered(nil)).to eq([false, false, false])
    expect(offered(' , ')).to eq([false, false, false])
    expect(offered('7, 12')).to eq([true, true, false])
    expect(offered('*')).to eq([true, true, true])
  end

  it 'offers comments to nobody by an entry that is no id' do
    ['12 1', '12;1', '12abc', '012', '+12', '12.0', '* 12'].each { |entry| expect([entry, *offered(entry)]).to eq([entry, false, false, false]) }
    expect(offered('12 7, 1')).to eq([true, false, true])
  end

  describe 'the accounts whose comments the AI service may answer' do
    let(:first) { create(:account) }
    let(:second) { create(:account) }
    let(:without) { create(:account) }
    let(:nobody) { [[false, false, false], [nil, nil, nil], []] }

    before { [first, second].each { |account| connect_ai_agent(account, []) } }

    # What the pages go by, what asks the service and sends for it, and what
    # looks for the accounts it is asked for.
    def allowed(accounts)
      with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: '*', INCLAMO_META_COMMENT_AI_ACCOUNTS: accounts) do
        all = [first, second, without]
        [all.map { |account| described_class.ai_offered_to?(account.id) },
         all.map { |account| described_class.ai_connection(account.id)&.account_id },
         described_class.ai_connections.order(:account_id).pluck(:account_id)]
      end
    end

    it 'are those the operator names, or all, and none by default' do
      [nil, '', ' , '].each { |none| expect(allowed(none)).to eq(nobody) }
      expect(allowed("#{second.id}, #{without.id}")).to eq([[false, true, true], [nil, second.id, nil], [second.id]])
      expect(allowed('*')).to eq([[true, true, true], [first.id, second.id, nil], [first.id, second.id]])
    end

    it 'are none by an entry that is no id, though it begins with one' do
      ["#{first.id} #{second.id}", "#{first.id};#{second.id}", "#{first.id}abc", "0#{first.id}", "+#{first.id}", "#{first.id}.0"].each do |entry|
        expect([entry, allowed(entry)]).to eq([entry, nobody])
      end
      expect(allowed("#{first.id} #{without.id}, #{second.id}")).to eq([[false, true, false], [nil, second.id, nil], [second.id]])
    end
  end

  it 'takes a choice of nobody for the careful one' do
    expect(described_class::CAREFUL).to eq(modes: described_class.modes('product_question' => 'draft', 'link_request' => 'draft'), no_answer: 'staff')
  end

  it 'can take comments in with a Facebook app and its secret, and not without either' do
    ready = [{}, { secret: nil }, { id: nil }, { secret: '' }].map do |app|
      use_facebook_app(**app)
      described_class.receiver_ready?
    end

    expect(ready).to eq([true, false, false, false])
  end

  it 'says what happens to every kind of comment, two of which are chosen for' do
    expect(described_class.modes('link_request' => 'automatic', 'product_question' => 'draft').to_a).to eq(
      [%w[product_question draft], %w[link_request automatic], %w[complaint staff], %w[criticism staff], %w[insult staff], %w[team_request staff],
       %w[spam skip]]
    )
  end

  it 'takes nothing else for a choice' do
    draft = { 'product_question' => 'draft', 'link_request' => 'draft' }

    [nil, 'draft', [], {}, draft.except('link_request'), draft.merge('link_request' => 'staff'), draft.merge('link_request' => nil),
     draft.merge('link_request' => ['draft']), draft.merge('spam' => 'skip')].each { |choice| expect(described_class.modes(choice)).to be_nil }
  end
end
