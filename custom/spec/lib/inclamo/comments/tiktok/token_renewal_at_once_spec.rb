# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# Two processes that renew the same TikTok token at the same moment: TikTok is
# asked once, since a second use of a refresh token could be refused and end a
# good authorization. Another thread sees only committed rows and only the real
# Redis, so these examples run without the spec's wrapping transaction and remove
# what they made afterwards.
RSpec.describe Inclamo::Comments::Tiktok::TokenRenewal do
  include TiktokCommentsStubs

  self.use_transactional_tests = false

  around { |example| with_tiktok_comments { example.run } }

  let(:account) { create(:account) }
  let!(:comment_account) { connect_tiktok(account, inbox: false, authorization: { access_token_expires_at: 1.hour.from_now }) }
  let(:authorization) { comment_account.authorization }
  let(:asked) { Queue.new }
  let(:answer_now) { Queue.new }
  let(:threads) { [] }

  after do
    3.times { answer_now << true }
    threads.each { |thread| thread.join(5) }
    Inclamo::CommentAccount.where(account_id: account.id).destroy_all
    account.destroy!
  end

  # TikTok's answer to a renewal comes when the example lets it.
  def stub_slow_renewal
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token') do
      asked << true
      answer_now.pop
      tiktok_grant
    end
  end

  def at_once
    threads << Thread.new { ActiveRecord::Base.connection_pool.with_connection { yield(Inclamo::CommentAuthorization.find(authorization.id)) } }
    threads.last
  end

  it 'asks TikTok once, and the second run leaves it to the first' do
    renewal = stub_slow_renewal
    first = at_once { |record| described_class.call(record) }
    asked.pop

    second = at_once { |record| described_class.call(record) }
    expect(second.value).to eq(:busy)

    answer_now << true
    expect(first.value).to eq(:renewed)
    expect(at_once { |record| described_class.call(record) }.value).to eq(:not_due)
    expect(renewal).to have_been_requested.once
  end

  it 'gives a call whose token was refused meanwhile the new token of the renewal that runs already' do
    renewal = stub_slow_renewal
    first = at_once { |record| described_class.call(record) }
    asked.pop

    waiting = at_once { |record| described_class.replacement(record, refused: TiktokCommentsStubs::ACCESS_TOKEN) }
    expect(waiting.join(0.5)).to be_nil

    answer_now << true
    expect(waiting.value).to eq('act.new-access-token-for-specs')
    expect(first.value).to eq(:renewed)
    expect(renewal).to have_been_requested.once
  end
end
