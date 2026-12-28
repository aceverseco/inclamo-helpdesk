# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# The specs' own marketplace is held to the same contract as a real one, so
# what the engine's specs prove with it holds for them.
RSpec.describe Inclamo::Marketplaces::TestAdapter do
  include_context 'with the test marketplace'

  let(:connection) { build(:inclamo_marketplace_connection, platform: 'test', credentials: { 'token' => 'test-key' }) }

  def platform_answers(how)
    errors = Inclamo::Marketplaces::Error
    described_class.shops = { 'test-key' => '101' } unless how == :wrong_key
    described_class.failure = { wrong_key: errors::Unauthorized, no_right: errors::Forbidden,
                                throttled: errors::Throttled, broken: errors::Unavailable, silent: errors::Timeout,
                                nonsense: errors::InvalidResponse }[how]&.new('test did not answer')
  end

  it_behaves_like 'a marketplace adapter'

  it_behaves_like 'a marketplace adapter that reads' do
    let(:page_size) { 7 }

    def platform_holds(messages)
      described_class.reset!
      described_class.dialogs.page_size = 3
      messages.each { |message| described_class.dialogs.write(dialog_id(message[:dialog]), message[:text], at: message[:at]) }
    end

    def dialog_id(word)
      "101:#{word}"
    end
  end

  context 'when the platform itself writes to the shop' do
    before { described_class.other_side = :platform_operator }

    it_behaves_like 'a marketplace adapter'
  end
end
