# frozen_string_literal: true

require 'rails_helper'

# The account's user limit as data (Inclamo::UserLimit): what Chatwoot's
# refusal of a new user says however it is read, and how a `limits` value
# that is not an object is read.
RSpec.describe Inclamo::UserLimit do
  after { Current.reset }

  describe 'the refusal of a new user' do
    it 'carries the plan\'s text in its message, its string, its inspection and any interpolation' do
      Current.account = create(:account, limits: { 'agents' => 5 })
      error = AgentBuilder::LimitExceededError.new
      text = I18n.t('inclamo.user_limit.reached_plan', count: 5)

      expect([error.message, error.to_s, "refused: #{error}", error.full_message(highlight: false)]).to all(include(text))
      expect(error.inspect).to include(text)
      expect([error.message, error.to_s, error.inspect]).to all(satisfy { |read| read.exclude?('purchase more licenses') })
    end

    it 'carries the text without a plan where no account is current' do
      expect(AgentBuilder::LimitExceededError.new.to_s).to eq(I18n.t('inclamo.user_limit.reached'))
    end
  end

  describe 'a limits value that is not an object' do
    ['agents', [5], 5].each do |value|
      it "reads #{value.inspect} as no limit, and the next write replaces it" do
        account = create(:account)
        account.update_column(:limits, value) # rubocop:disable Rails/SkipsModelValidations
        account.reload

        expect(described_class.of(account)).to be_nil
        expect(account.usage_limits[:agents]).to eq(ChatwootApp.max_limit)

        described_class.write!(account, 5)
        expect(account.reload.limits).to eq('agents' => 5)
      end
    end

    it 'reads a missing value as no limit, and removing the limit leaves an empty object' do
      account = create(:account)
      account.update_column(:limits, nil) # rubocop:disable Rails/SkipsModelValidations
      account.reload

      expect(described_class.of(account)).to be_nil
      described_class.write!(account, nil)
      expect(account.reload.limits).to eq({})
    end
  end
end
