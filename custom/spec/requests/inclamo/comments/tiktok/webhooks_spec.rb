# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# TikTok's webhook of comments (docs/behavior/social-comments/spec.md, "TikTok's
# events are taken only with its signature, once").
RSpec.describe "TikTok's comment events", type: :request do
  include TiktokCommentsStubs
  include ActiveJob::TestHelper

  let(:body) { tiktok_event('insert').to_json }
  let(:job) { Inclamo::Comments::EventsJob }

  around { |example| with_tiktok_comments { example.run } }

  def deliver(payload = body, signature: signed_tiktok(payload), **headers)
    post '/inclamo/comments/tiktok/webhook', params: payload, headers: { 'CONTENT_TYPE' => 'application/json', 'Tiktok-Signature' => signature, **headers }
    response.status
  end

  it 'are handed to the job at once, without the text of the comment' do
    expect { expect(deliver).to eq(200) }.to have_enqueued_job(job).with('tiktok', [
      hash_including('id' => TiktokCommentsStubs::OPEN_ID, 'changes' => [
        { 'field' => 'comment.update', 'value' => { 'comment_id' => '7310000000000000001', 'video_id' => TiktokCommentsStubs::VIDEO_ID,
                                                    'comment_action' => 'insert', 'timestamp' => be_an(Integer) } }
      ])
    ])
    expect(enqueued_jobs.to_s).not_to match(/lamp|#{Regexp.escape(TiktokCommentsStubs::COMMENTER)}/)
  end

  it 'are refused without a right signature over the body as it came' do
    signature = signed_tiktok(body)

    [nil, 'nonsense', signed_tiktok(body, secret: 'another-secret'), signature.sub(/s=../, 's=zz'), signature.upcase].each do |wrong|
      expect(deliver(signature: wrong)).to eq(401), wrong.inspect
    end
    expect(deliver("#{body} ", signature: signature)).to eq(401)
    expect(job).not_to have_been_enqueued
  end

  it 'are refused when they were signed more than five minutes ago, and taken once within that time' do
    expect(deliver(signature: signed_tiktok(body, at: 6.minutes.ago))).to eq(401)
    expect(deliver(signature: signed_tiktok(body, at: 6.minutes.from_now))).to eq(401)

    signature = signed_tiktok(body, at: 4.minutes.ago)
    expect { 2.times { expect(deliver(signature: signature)).to eq(200) } }.to have_enqueued_job(job).once
  end

  it 'are taken again when they could not be handed over' do
    signature = signed_tiktok(body)
    allow(job).to receive(:perform_later).and_raise(Redis::CannotConnectError)
    expect(deliver(signature: signature)).to eq(500)

    allow(job).to receive(:perform_later).and_call_original
    expect { deliver(signature: signature) }.to have_enqueued_job(job).once
  end

  it 'of anything else, and those that say nothing readable, are answered and dropped' do
    others = [tiktok_event('insert').merge(event: 'post.publish.complete'), tiktok_event('insert').merge(content: 'not json'),
              tiktok_event('insert').except(:user_openid), {}]
    others.each { |event| expect(deliver(event.to_json)).to eq(200) }
    expect(deliver('[1]')).to eq(400)
    expect(deliver('a' * 70_000)).to eq(413)
    expect(job).not_to have_been_enqueued
  end

  it 'are counted and dropped while the platform is off, and are not there without the app' do
    record = connect_tiktok(create(:account))

    with_modified_env(INCLAMO_COMMENTS_TIKTOK: 'false') { expect(deliver).to eq(200) }
    expect(record.reload.dropped_events).to eq(1)

    with_modified_env(TIKTOK_BUSINESS_APP_SECRET: '') { expect(deliver).to eq(404) }
    expect(job).not_to have_been_enqueued
  end

  it "keep the comment out of the request log's parameters, where another call's content stays" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

    logged = filter.filter(tiktok_event('insert').stringify_keys)
    expect(logged).to include('content' => '[FILTERED]', 'user_openid' => TiktokCommentsStubs::OPEN_ID)
    expect(filter.filter('content' => 'A message')).to eq('content' => 'A message')
  end
end
