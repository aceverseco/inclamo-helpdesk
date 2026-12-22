# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The calls for an Instagram account's comments, as Meta's reference describes
# them, with the token of the Page it is linked to.
RSpec.describe Inclamo::Comments::InstagramClient do
  include MetaCommentsStubs

  around { |example| with_comments_on { example.run } }

  let(:page) { MetaCommentsStubs::PAGE_ID }
  let(:instagram) { MetaCommentsStubs::INSTAGRAM_ID }
  let(:client) { described_class.new(account_id: instagram, page_id: page, access_token: MetaCommentsStubs::PAGE_TOKEN) }
  let(:media_id) { '17900000000000001' }
  let(:comment_id) { '18000000000000001' }
  let(:seen) { [] }

  it "answers the account's media as posts" do
    stub_graph(:get, "#{instagram}/media", {
                 data: [{ id: media_id, caption: 'Our new desk lamp', media_type: 'VIDEO', media_product_type: 'REELS', media_url: 'https://cdn.example/1.mp4',
                          thumbnail_url: 'https://cdn.example/1.jpg', permalink: 'https://www.instagram.com/reel/abc/', timestamp: '2026-12-01T09:00:00+0000',
                          comments_count: 12 }]
               })

    posts = client.posts

    expect(posts.after).to be_nil
    expect(posts.items.first).to have_attributes(
      external_id: media_id, caption: 'Our new desk lamp', media_type: 'REELS', preview_url: 'https://cdn.example/1.jpg',
      permalink: 'https://www.instagram.com/reel/abc/', posted_at: Time.utc(2026, 12, 1, 9), comments_count: 12
    )
  end

  it "answers the account's own name" do
    stub_graph(:get, instagram, { id: instagram, username: 'example.store' }, seen: seen)

    expect(client.username).to eq('example.store')
    expect(graph_query(seen.first)).to include('fields' => 'username')
  end

  describe 'the comments of a media' do
    let(:answer) { instagram_comment(id: '18000000000000002', from: { id: instagram, username: 'example.store' }, text: 'Yes, it is') }
    # More replies than one page holds.
    let(:many) { { data: [answer], paging: { cursors: { after: 'r1' }, next: 'n' } } }

    it 'come with their replies under them' do
      replies = { data: [answer.merge(parent_id: comment_id)] }
      stub_graph(:get, "#{media_id}/comments", { data: [instagram_comment(id: comment_id, replies: replies)] }, seen: seen)

      reading = client.comments(media_id)

      expect(reading.complete).to be(true)
      expect(reading.comments).to match(
        [have_attributes(external_id: comment_id, parent_external_id: nil, post_external_id: media_id, author_id: '6000000000000001',
                         author_name: 'jamie.example', text: 'Is it in stock?', hidden: false, liked: nil, written_at: Time.utc(2026, 12, 20, 10)),
         have_attributes(external_id: '18000000000000002', parent_external_id: comment_id, post_external_id: media_id, author_id: instagram)]
      )
      expect(graph_query(seen.first)).to include('limit' => '50', 'fields' => a_string_including('hidden', 'replies.limit(50){'))
    end

    it 'are read further where a comment has more replies than a page' do
      stub_graph(:get, "#{media_id}/comments", { data: [instagram_comment(id: comment_id, replies: many)] })
      stub_graph(:get, "#{comment_id}/replies", { data: [instagram_comment(id: '18000000000000003')] }, seen: seen)

      reading = client.comments(media_id)

      expect(reading.complete).to be(true)
      expect(reading.comments.map(&:external_id)).to eq([comment_id, '18000000000000002', '18000000000000003'])
      expect(reading.comments.map(&:post_external_id).uniq).to eq([media_id])
      expect(graph_query(seen.first)['after']).to eq('r1')
    end

    it 'are not complete when the rest of the replies cannot be read' do
      stub_graph(:get, "#{media_id}/comments", { data: [instagram_comment(id: comment_id, replies: many)] })
      stub_graph(:get, "#{comment_id}/replies", graph_error(4), status: 400)

      reading = client.comments(media_id)

      expect(reading).to have_attributes(complete: false, error: an_instance_of(Inclamo::Comments::Error::Throttled))
      expect(reading.comments.size).to eq(2)
    end
  end

  it 'publishes a reply on the replies of a comment and finds it there' do
    stub_graph(:post, "#{comment_id}/replies", { id: '18000000000000009' }, seen: seen)
    stub_graph(:get, "#{comment_id}/replies", { data: [instagram_comment(id: '18000000000000009', text: 'In stock')] })

    expect(client.reply(comment_id, 'In stock')).to eq('18000000000000009')
    expect(graph_form(seen.first)).to eq('message' => 'In stock')
    expect(client.replies(comment_id).comments).to contain_exactly(have_attributes(external_id: '18000000000000009', parent_external_id: comment_id))
  end

  it 'hides and shows by a parameter of its own, and likes as the account' do
    stub_graph(:post, comment_id, { success: true }, seen: seen)
    stub_graph(:post, "#{instagram}/likes", { success: true }, seen: seen)
    stub_graph(:delete, "#{instagram}/likes", { success: true }, seen: seen)
    delete = stub_graph(:delete, comment_id, { success: true })

    results = %i[hide show like unlike delete].map { |action| client.public_send(action, comment_id) }

    expect(results).to all(be(true))
    expect(seen.map { |request| graph_query(request).slice('hide', 'comment_id') }).to eq(
      [{ 'hide' => 'true' }, { 'hide' => 'false' }, { 'comment_id' => comment_id }, { 'comment_id' => comment_id }]
    )
    expect(delete).to have_been_requested.once
  end

  it 'sends a private message as text through the Page, and no button' do
    stub_graph(:post, "#{page}/messages", { recipient_id: '6000000000000001', message_id: 'mid.1' }, seen: seen)

    expect(client.private_message(comment_id, text: 'Here: https://example.com/lamp')).to have_attributes(message_id: 'mid.1', recipient_id: '6000000000000001')
    expect(JSON.parse(seen.first.body)).to eq('recipient' => { 'comment_id' => comment_id }, 'message' => { 'text' => 'Here: https://example.com/lamp' })
    expect { client.private_message(comment_id, text: 'x', button: { title: 'a', url: 'https://example.com' }) }.to raise_error(ArgumentError)
  end

  it 'is the client of an Instagram account' do
    account = create(:account)
    record = create(:inclamo_comment_account, :instagram, account: account, direct_inbox: connect_page(account))

    expect(record.client).to be_a(described_class)
  end
end
