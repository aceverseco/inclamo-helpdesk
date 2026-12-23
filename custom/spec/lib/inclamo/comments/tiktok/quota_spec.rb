# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# TikTok's limits (docs/behavior/social-comments/spec.md, "The helpdesk stays
# inside TikTok's limits"), counted for every process of the installation.
RSpec.describe Inclamo::Comments::Tiktok::Quota do
  include TiktokCommentsStubs

  around { |example| with_real_redis { example.run } }

  let(:endpoint) { 'business/comment/list' }

  def take(times = 1, to: endpoint, account: 'one', **)
    times.times { described_class.take(to, account_id: account, until_time: Time.current, **) }
  end

  before { stub_const("#{described_class}::PER_APP_A_SECOND", 10_000) }

  it 'takes 40 calls a minute of one account for one endpoint, and refuses the next without sending it' do
    take(40)

    expect { take }.to raise_error(Inclamo::Comments::Error::Throttled) { |error| expect(error).not_to be_outcome_unknown }
    expect { take(1, to: 'business/comment/hide') }.not_to raise_error
    expect { take(1, account: 'two') }.not_to raise_error
  end

  it 'takes 600 calls a minute of all accounts' do
    15.times { |number| take(40, account: "account-#{number}") }

    expect { take(1, account: 'one more') }.to raise_error(Inclamo::Comments::Error::Throttled)
  end

  it 'leaves a reading of posts a smaller share, so that people and events go on' do
    take(32, reading: true)

    expect { take(1, reading: true) }.to raise_error(Inclamo::Comments::Error::Throttled)
    expect { take(8) }.not_to raise_error
  end

  it 'waits for its turn as long as it may, and frees a call a minute after it was made' do
    take(40)
    slept = []
    allow(described_class).to receive(:sleep) { |seconds| slept << seconds && travel(seconds + 1) }

    described_class.take(endpoint, account_id: 'one', until_time: 2.minutes.from_now)

    expect(slept).to contain_exactly(be_between(50, 60))
  ensure
    travel_back
  end

  it 'leaves an endpoint alone for five minutes once TikTok refused a call for its limit' do
    described_class.pause!(endpoint)

    expect { take(1, account: 'another') }.to raise_error(Inclamo::Comments::Error::Throttled)
    expect { take(1, to: 'business/comment/hide') }.not_to raise_error
  end

  it 'counts calls made at once by several processes together' do
    refused = Queue.new
    threads = Array.new(4) do
      Thread.new do
        15.times { take } # 60 calls in all
      rescue Inclamo::Comments::Error::Throttled
        refused << true
      end
    end
    threads.each(&:join)

    expect(refused.size).to be_positive
    counted = Redis::Alfred.with { |redis| redis.zcard('INCLAMO_TIKTOK_COMMENTS_QUOTA::business/comment/list::account:one') }
    expect(counted).to eq(40)
  end
end
