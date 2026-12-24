# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# Meta's own calls, as they reach the helpdesk: the address of a Page's webhook
# with Meta's signature.
RSpec.describe "A Page's webhook with comments" do
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:body) do
    { object: 'page', entry: [
      { id: page_id, time: 1_766_224_800,
        messaging: [{ sender: { id: '5000000000000001' }, recipient: { id: page_id }, timestamp: 1_766_224_800_000, message: { mid: 'm_1', text: 'Hello' } }] },
      { id: page_id, time: 1_766_224_800,
        changes: [{ field: 'feed', value: { item: 'comment', verb: 'add', comment_id: '10_20', post_id: "#{page_id}_10", message: 'How much?',
                                            from: { id: '5000000000000001', name: 'Jamie Example' } } }] }
    ] }.to_json
  end

  around { |example| with_comments_on { example.run } }

  def deliver(secret)
    signature = "sha1=#{OpenSSL::HMAC.hexdigest('SHA1', secret, body)}"
    post '/bot', params: body, headers: { 'CONTENT_TYPE' => 'application/json', 'HTTP_X_HUB_SIGNATURE' => signature }
  end

  it 'is answered at once, with the message and the comment each on its own way' do
    expect { deliver(MetaCommentsStubs::META_APP_SECRET) }
      .to have_enqueued_job(Webhooks::FacebookEventsJob).once.and have_enqueued_job(Inclamo::Comments::EventsJob).once

    expect(response).to have_http_status(:ok)
  end

  it 'is refused without the signature of our app' do
    expect { deliver('another-secret-for-specs') }.not_to have_enqueued_job

    expect(response).to have_http_status(:bad_request)
  end
end
