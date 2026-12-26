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

  it 'lets the AI service answer comments in the accounts the operator names, or in all, and in none by default' do
    first, second = create_list(:account, 2).each { |account| connect_ai_agent(account, []) }
    without = create(:account)
    allowed = lambda do |accounts|
      with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: '*', INCLAMO_META_COMMENT_AI_ACCOUNTS: accounts) do
        all = [first, second, without]
        [all.map { |account| described_class.ai_offered_to?(account.id) },
         all.map { |account| described_class.ai_connection(account.id)&.account_id },
         described_class.ai_connections.order(:account_id).pluck(:account_id)]
      end
    end

    [nil, '', ' , '].each { |none| expect(allowed.call(none)).to eq([[false, false, false], [nil, nil, nil], []]) }
    expect(allowed.call("#{second.id}, #{without.id}")).to eq([[false, true, true], [nil, second.id, nil], [second.id]])
    expect(allowed.call('*')).to eq([[true, true, true], [first.id, second.id, nil], [first.id, second.id]])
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
