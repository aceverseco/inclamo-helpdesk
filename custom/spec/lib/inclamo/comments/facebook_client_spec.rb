# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The calls for a Facebook Page's comments, as Meta's reference describes them,
# and what becomes of Meta's errors.
RSpec.describe Inclamo::Comments::FacebookClient do
  include MetaCommentsStubs

  around { |example| with_comments_on { example.run } }

  let(:page) { MetaCommentsStubs::PAGE_ID }
  let(:client) { described_class.new(account_id: page, page_id: page, access_token: MetaCommentsStubs::PAGE_TOKEN) }
  let(:post_id) { "#{page}_10" }
  let(:comment_id) { '10_20' }
  let(:seen) { [] }

  describe "the Page's subscription" do
    let(:messages) { %w[messages messaging_postbacks] }

    # Meta answers what the Page has at that moment, for every app it sends events to.
    def stub_subscriptions(*answers)
      stub_request(:get, %r{/#{page}/subscribed_apps\?}).to_return(
        *answers.map do |fields|
          ours = { id: MetaCommentsStubs::META_APP_ID, subscribed_fields: fields }
          { status: 200, body: { data: [{ id: '1', subscribed_fields: ['feed'] }, (ours if fields)].compact }.to_json }
        end
      )
    end

    it "keeps the Page's present fields when it adds the feed, and answers what the Page has then" do
      stub_subscriptions(messages, [*messages, 'feed'])
      stub_graph(:post, "#{page}/subscribed_apps", { success: true }, seen: seen)

      expect(client.subscribe_to_feed).to eq([*messages, 'feed'])
      expect(graph_form(seen.first)).to eq('subscribed_fields' => 'messages,messaging_postbacks,feed')
    end

    it 'sends nothing when the feed is there already, or when the present fields cannot be read' do
      change = stub_graph(:post, "#{page}/subscribed_apps", { success: true })
      stub_subscriptions(['feed'])
      expect(client.subscribe_to_feed).to eq(['feed'])

      stub_graph(:get, "#{page}/subscribed_apps", graph_error(200), status: 403)
      expect { client.subscribe_to_feed }.to raise_error(Inclamo::Comments::Error::PermissionMissing)
      expect(change).not_to have_been_requested
    end

    it 'asks for direct messages too when the Page sends this app nothing' do
      stub_subscriptions(nil)
      stub_graph(:post, "#{page}/subscribed_apps", { success: true }, seen: seen)

      client.subscribe_to_feed

      expect(graph_form(seen.first)['subscribed_fields'].split(',')).to eq(
        %w[messages message_deliveries message_echoes message_reads standby messaging_handovers messaging_postbacks feed]
      )
    end

    it 'takes the feed out and keeps the rest' do
      stub_subscriptions([*messages, 'feed'], messages)
      stub_graph(:post, "#{page}/subscribed_apps", { success: true }, seen: seen)

      expect(client.unsubscribe_from_feed).to eq(messages)
      expect(graph_form(seen.first)['subscribed_fields']).to eq('messages,messaging_postbacks')
    end
  end

  describe 'reading' do
    it "sends the Page's token with its proof and names the fields it wants" do
      stub_graph(:get, "#{page}/published_posts", { data: [], paging: {} }, seen: seen)

      client.posts

      expect(graph_query(seen.first)).to include(
        'access_token' => MetaCommentsStubs::PAGE_TOKEN,
        'appsecret_proof' => OpenSSL::HMAC.hexdigest('SHA256', MetaCommentsStubs::META_APP_SECRET, MetaCommentsStubs::PAGE_TOKEN),
        'fields' => 'id,message,story,created_time,updated_time,permalink_url,full_picture,status_type,is_published', 'limit' => '50'
      )
    end

    it 'answers a page of posts and the cursor of the next one' do
      stub_graph(:get, "#{page}/published_posts", {
                   data: [{ id: post_id, message: 'Our new desk lamp', created_time: '2026-12-01T09:00:00+0000', updated_time: '2026-12-20T10:00:00+0000',
                            permalink_url: 'https://www.facebook.com/example/posts/10', full_picture: 'https://scontent.example/10.jpg',
                            status_type: 'added_photos', is_published: true }],
                   paging: { cursors: { before: 'a', after: 'b' }, next: 'https://graph.facebook.com/next' }
                 })

      posts = client.posts

      expect(posts.after).to eq('b')
      expect(posts.items.first).to have_attributes(
        external_id: post_id, caption: 'Our new desk lamp', permalink: 'https://www.facebook.com/example/posts/10', media_type: 'added_photos',
        preview_url: 'https://scontent.example/10.jpg', posted_at: Time.utc(2026, 12, 1, 9), updated_at: Time.utc(2026, 12, 20, 10), published: true
      )
    end

    it 'reads every page of a post with the replies, and says that the reading is complete' do
      reply = facebook_comment(id: '10_21', user_likes: true, is_hidden: true, parent: { id: comment_id }, attachment: { type: 'photo' })
      stub_request(:get, %r{/#{post_id}/comments\?}).to_return do |request|
        seen << request
        first = { data: [reply], paging: { cursors: { after: 'c1' }, next: 'n' } }
        last = { data: [facebook_comment(id: comment_id)], paging: { cursors: { after: 'c2' } } }
        { status: 200, body: (graph_query(request).key?('after') ? last : first).to_json }
      end

      reading = client.comments(post_id)

      expect(reading).to have_attributes(complete: true, error: nil)
      expect(reading.comments.map(&:external_id)).to eq(['10_21', comment_id])
      expect(reading.comments.first).to have_attributes(
        parent_external_id: comment_id, post_external_id: post_id, author_id: '5000000000000001', author_name: 'Jamie Example',
        text: 'How much is the lamp?', attachment_type: 'photo', written_at: Time.utc(2026, 12, 20, 10), hidden: true, liked: true
      )
      expect(seen.map { |request| graph_query(request).slice('filter', 'order', 'after') }).to eq(
        [{ 'filter' => 'stream', 'order' => 'reverse_chronological' }, { 'filter' => 'stream', 'order' => 'reverse_chronological', 'after' => 'c1' }]
      )
    end

    it 'does not call a reading complete that stopped at the limit' do
      stub_graph(:get, "#{post_id}/comments", { data: [facebook_comment], paging: { cursors: { after: 'c1' }, next: 'n' } })

      reading = client.comments(post_id, max_pages: 2)

      expect(reading).to have_attributes(complete: false, error: nil)
      expect(reading.comments.size).to eq(2)
    end

    it 'does not call a reading complete that an error cut, and keeps what it read' do
      stub_request(:get, %r{/#{post_id}/comments\?}).to_return(
        { status: 200, body: { data: [facebook_comment], paging: { cursors: { after: 'c1' }, next: 'n' } }.to_json }, { status: 500, body: 'oops' }
      )

      reading = client.comments(post_id)

      expect(reading).to have_attributes(complete: false, error: an_instance_of(Inclamo::Comments::Error::Unavailable))
      expect(reading.comments.size).to eq(1)
    end

    it 'raises when the first page fails' do
      stub_graph(:get, "#{post_id}/comments", graph_error(190), status: 400)

      expect { client.comments(post_id) }.to raise_error(Inclamo::Comments::Error::Unauthorized)
    end

    it 'reads one comment and one post by id' do
      stub_graph(:get, comment_id, facebook_comment(id: comment_id))
      stub_graph(:get, post_id, { id: post_id, story: 'Example Store updated their cover photo.' })

      expect(client.comment(comment_id)).to have_attributes(external_id: comment_id, parent_external_id: nil, hidden: false, liked: false)
      expect(client.post(post_id)).to have_attributes(external_id: post_id, caption: 'Example Store updated their cover photo.', posted_at: nil)
    end
  end

  describe 'actions' do
    it 'publishes a reply under the comment and answers its id' do
      stub_graph(:post, "#{comment_id}/comments", { id: '10_30' }, seen: seen)

      expect(client.reply(comment_id, 'It is 49 pounds & in stock')).to eq('10_30')
      expect(graph_form(seen.first)).to eq('message' => 'It is 49 pounds & in stock')
      expect(seen.first.uri.query).not_to include('pounds')
    end

    it 'finds the replies under a comment' do
      stub_graph(:get, "#{comment_id}/comments", { data: [facebook_comment(id: '10_30', from: { id: page, name: 'Example Store' })] })

      expect(client.replies(comment_id).comments).to contain_exactly(have_attributes(external_id: '10_30', parent_external_id: comment_id, author_id: page))
    end

    it 'hides, shows, likes, takes the like back and deletes' do
      stub_graph(:post, comment_id, { success: true }, seen: seen)
      others = [stub_graph(:post, "#{comment_id}/likes", { success: true }), stub_graph(:delete, "#{comment_id}/likes", { success: true }),
                stub_graph(:delete, comment_id, { success: true })]

      results = %i[hide show like unlike delete].map { |action| client.public_send(action, comment_id) }

      expect(results).to all(be(true))
      expect(seen.map { |request| graph_form(request) }).to eq([{ 'is_hidden' => 'true' }, { 'is_hidden' => 'false' }])
      expect(others).to all(have_been_requested.once)
    end

    it 'sends a private message to the comment through the Page, with a link as a button' do
      stub_graph(:post, "#{page}/messages", { recipient_id: '5000000000000001', message_id: 'm_1' }, seen: seen)

      sent = client.private_message(comment_id, text: 'Here it is', button: { title: 'See it', url: 'https://example.com/lamp' })

      expect(sent).to have_attributes(message_id: 'm_1', recipient_id: '5000000000000001')
      expect(JSON.parse(seen.first.body)).to eq(
        'recipient' => { 'comment_id' => comment_id },
        'message' => { 'attachment' => { 'type' => 'template', 'payload' => {
          'template_type' => 'button', 'text' => 'Here it is', 'buttons' => [{ 'type' => 'web_url', 'url' => 'https://example.com/lamp', 'title' => 'See it' }]
        } } }
      )
    end

    it 'sends a private message without a button as text' do
      stub_graph(:post, "#{page}/messages", { recipient_id: '5000000000000001', message_id: 'm_2' }, seen: seen)

      client.private_message(comment_id, text: 'Hello')

      expect(JSON.parse(seen.first.body)['message']).to eq('text' => 'Hello')
    end

    it 'refuses an id that would change the address' do
      expect { client.delete('1/likes?x=') }.to raise_error(ArgumentError)
    end
  end

  describe "Meta's errors" do
    def error_for(body, status: 400)
      stub_graph(:post, comment_id, body, status: status)
      client.hide(comment_id)
    rescue Inclamo::Comments::Error => e
      e
    end

    it 'keep the code, the reason for a person and the trace id, and nothing of the request' do
      error = error_for(graph_error(100, subcode: 1_545_041, message: 'Invalid parameter', error_user_msg: 'This comment cannot be hidden.'))

      expect(error).to be_an_instance_of(Inclamo::Comments::Error::Refused)
      expect(error).to have_attributes(code: 100, subcode: 1_545_041, reason: 'This comment cannot be hidden.', trace_id: 'trace-for-specs',
                                       http_status: 400, outcome_unknown?: false)
      expect(error.message).to eq('Meta error 100/1545041')
    end

    it 'tell a refusal from an unknown outcome' do
      errors = Inclamo::Comments::Error
      expected = {
        graph_error(4) => [errors::Throttled, false], graph_error(613) => [errors::Throttled, false], graph_error(190) => [errors::Unauthorized, false],
        graph_error(10) => [errors::PermissionMissing, false], graph_error(283) => [errors::PermissionMissing, false],
        graph_error(368) => [errors::Blocked, false], graph_error(100, subcode: 33) => [errors::NotFound, false],
        graph_error(1) => [errors::Unavailable, true], graph_error(2) => [errors::Unavailable, true],
        graph_error(9999, is_transient: true) => [errors::Unavailable, true], graph_error(9999) => [errors::Refused, false]
      }

      expect(expected.keys.to_h { |body| [body, error_for(body).then { |error| [error.class, error.outcome_unknown?] }] }).to eq(expected)
    end

    it 'leave the outcome unknown after a server error, a timeout or an answer without a result' do
      expect(error_for('<html>', status: 502)).to have_attributes(class: Inclamo::Comments::Error::Unavailable, outcome_unknown?: true)
      expect(error_for('<html>', status: 200)).to have_attributes(class: Inclamo::Comments::Error::InvalidResponse, outcome_unknown?: true)
      expect(error_for({}, status: 200)).to have_attributes(class: Inclamo::Comments::Error::InvalidResponse, outcome_unknown?: true)
      expect(error_for({ success: false }, status: 200)).to have_attributes(class: Inclamo::Comments::Error::Refused, outcome_unknown?: false)

      stub_request(:post, %r{/#{comment_id}\?}).to_raise(Net::ReadTimeout)
      expect { client.hide(comment_id) }.to raise_error(Inclamo::Comments::Error::Timeout) { |error| expect(error.outcome_unknown?).to be(true) }
    end

    it 'say so when there is no token or no app to call with' do
      expect { described_class.new(account_id: page, page_id: page, access_token: nil) }.to raise_error(Inclamo::Comments::Error::NotConfigured)
      expect { described_class.new(account_id: page, page_id: page, access_token: 't', app_secret: nil) }.to raise_error(Inclamo::Comments::Error::NotConfigured)
    end

    it 'never print the token' do
      expect(client.inspect).not_to include(MetaCommentsStubs::PAGE_TOKEN)
    end
  end

  it "is the client of a Facebook account, with the token of its Page's inbox" do
    account = create(:account)
    record = create(:inclamo_comment_account, account: account, external_id: page, direct_inbox: connect_page(account))
    stub_graph(:get, comment_id, facebook_comment(id: comment_id), seen: seen)

    expect(record.client).to be_a(described_class)
    record.client.comment(comment_id)
    expect(graph_query(seen.first)['access_token']).to eq(MetaCommentsStubs::PAGE_TOKEN)

    record.update!(direct_inbox: nil)
    expect { record.client }.to raise_error(Inclamo::Comments::Error::NotConfigured)
  end
end
