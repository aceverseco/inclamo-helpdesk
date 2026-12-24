# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The comment events of an Instagram account, as Meta's webhook brings them:
# one kind of event, for a comment just written, and two of them for a comment
# under a boosted post.
RSpec.describe Inclamo::Comments::Receiving::Webhook do
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:instagram_id) { MetaCommentsStubs::INSTAGRAM_ID }
  let(:media_id) { '18100000000000001' }
  let(:account) { create(:account) }
  let!(:comment_account) do
    create(:inclamo_comment_account, :instagram, account: account, external_id: instagram_id, direct_inbox: connect_page(account),
                                                 started_at: 2.days.ago).tap { |record| Inclamo::Comments::Mapping.create_inbox!(record) }
  end
  let(:jamie) { { 'id' => '6000000000000001', 'username' => 'jamie.example' } }
  let(:robin) { { 'id' => '6000000000000002', 'username' => 'robin.example' } }
  # Instagram names the account by its scoped id, which is not its own id.
  let(:store) { { 'id' => '6900000000000009', 'username' => 'Example.Store' } }

  around { |example| with_comments_on { example.run } }

  before do
    Redis::Alfred.delete("inclamo:comments:instagram_name:#{instagram_id}")
    stub_graph(:get, instagram_id, { id: instagram_id, username: 'example.store' })
    stub_graph(:get, media_id, { id: media_id, caption: 'New lamp', media_product_type: 'REELS', permalink: 'https://www.instagram.com/reel/example/',
                                 thumbnail_url: 'https://cdn.example.com/reel.jpg', timestamp: 2.hours.ago.iso8601, comments_count: 1 })
  end

  def change(id, text: 'Is it in stock?', from: jamie, parent: nil, media: { 'id' => media_id, 'media_product_type' => 'REELS' }, key: 'id')
    { 'field' => 'comments', 'value' => { key => id, 'text' => text, 'from' => from, 'parent_id' => parent, 'media' => media }.compact }
  end

  def deliver(*changes, at: 1.minute.ago.to_i)
    described_class.new('instagram', { 'id' => instagram_id, 'time' => at, 'changes' => changes }).call
  end

  def comment(id)
    Inclamo::Comment.known('instagram', id)
  end

  def conversation_of(id)
    comment(id).thread.conversation
  end

  it "opens the commenter's conversation under the post, whatever Meta calls the comment's id and however it writes the time" do
    expect(deliver(change('18000000000000001'))).to be_empty
    expect(deliver(change('18000000000000002', from: robin, key: 'comment_id'), at: 1.minute.ago.to_i * 1000)).to be_empty

    conversation = conversation_of('18000000000000001')
    expect(conversation).to have_attributes(inbox_id: comment_account.inbox_id, custom_attributes: { 'inclamo_channel' => 'instagram_comment' })
    expect(conversation.contact.name).to eq('jamie.example')
    expect(conversation.messages.sole).to have_attributes(message_type: 'incoming', content: 'Is it in stock?')
    expect(comment('18000000000000001').post).to have_attributes(external_id: media_id, caption: 'New lamp', media_type: 'REELS', ad: false,
                                                                 preview_url: 'https://cdn.example.com/reel.jpg')
    expect(conversation_of('18000000000000002').messages.sole.created_at).to be_within(10.seconds).of(1.minute.ago)
  end

  describe 'under an ad' do
    let(:ad_media) { { 'id' => '18200000000000002', 'ad_id' => '2000000000000001', 'ad_title' => 'Lamps', 'media_product_type' => 'AD' } }
    let(:boosted) { change('18000000000000001', media: ad_media.merge('original_media_id' => media_id)) }
    let(:plain) { change('18000000000000001') }

    it 'gives one comment under the original post for the two notices about it, in either order' do
      [[boosted, plain], [plain, boosted]].each do |notices|
        Inclamo::CommentPost.destroy_all
        notices.each { |notice| expect(deliver(notice)).to be_empty }

        expect(Inclamo::Comment.sole).to have_attributes(from_ad: true, ad_id: '2000000000000001')
        expect(Inclamo::CommentPost.sole).to have_attributes(external_id: media_id, ad: false, media_type: 'REELS')
        expect(comment('18000000000000001').thread.conversation.messages.count).to eq(1)
      end
    end

    it 'keeps an ad that was not made from a post as an ad' do
      stub_graph(:get, ad_media['id'], { id: ad_media['id'], caption: 'Lamps on sale', media_product_type: 'AD', timestamp: 2.hours.ago.iso8601 })

      deliver(change('18000000000000001', media: ad_media))

      expect(comment('18000000000000001').post).to have_attributes(external_id: ad_media['id'], ad: true, caption: 'Lamps on sale')
    end

    it 'marks one by its ad when neither the event nor Instagram says what it is' do
      stub_graph(:get, ad_media['id'], graph_error(100, subcode: 33), status: 400)

      deliver(change('18000000000000001', media: ad_media.except('media_product_type')))

      expect(comment('18000000000000001').post).to have_attributes(ad: true, media_type: nil)
    end
  end

  describe "the account's own comment" do
    before { deliver(change('18000000000000001'), at: 5.minutes.ago.to_i) }

    it "written in Instagram's app is the team's reply in the commenter's conversation, known by the account's name" do
      deliver(change('18000000000000003', from: store, parent: '18000000000000001', text: 'Yes, it is'))

      expect(comment('18000000000000003')).to have_attributes(own: true, thread: comment('18000000000000001').thread)
      expect(conversation_of('18000000000000001').messages.outgoing.sole).to have_attributes(content: 'Yes, it is', status: 'delivered')
      expect(Conversation.count).to eq(1)
    end

    it "is known by its scoped id or the account's id without asking for the name" do
      scoped = store.merge('self_ig_scoped_id' => store['id'])

      deliver(change('18000000000000003', from: scoped, parent: '18000000000000001', text: 'Yes'),
              change('18000000000000004', from: { 'id' => instagram_id }, parent: '18000000000000001', text: 'It is'))

      expect(Inclamo::Comment.where(own: true).count).to eq(2)
      # Once, for the commenter's comment.
      expect(a_request(:get, %r{/#{instagram_id}\?.*fields=username})).to have_been_made.once
    end

    it "goes to the person it names when it answers a reply under somebody else's comment" do
      deliver(change('18000000000000002', from: robin, parent: '18000000000000001', text: 'And in black?'), at: 4.minutes.ago.to_i)

      deliver(change('18000000000000003', from: store, parent: '18000000000000001', text: '@Robin.Example yes, in black too'))
      deliver(change('18000000000000004', from: store, parent: '18000000000000001', text: '@somebody.else yes'))

      expect(comment('18000000000000003').thread).to eq(comment('18000000000000002').thread)
      expect(comment('18000000000000002').reply_external_id).to eq('18000000000000003')
      expect(comment('18000000000000004').thread).to eq(comment('18000000000000001').thread)
    end

    it "is not taken for a stranger's while the name cannot be asked, and is told by the known name when it is refused" do
      Redis::Alfred.delete("inclamo:comments:instagram_name:#{instagram_id}")
      stub_graph(:get, instagram_id, {}, status: 503)
      echo = change('18000000000000003', from: store, parent: '18000000000000001', text: 'Yes')
      expect(deliver(echo)).to eq([echo])
      expect(comment('18000000000000003')).to be_nil

      stub_graph(:get, instagram_id, graph_error(10), status: 400)
      expect(deliver(echo)).to be_empty
      expect(comment('18000000000000003').own).to be(true)
    end
  end

  it "takes comments during a live video from Chatwoot's job, and does not show them" do
    live = change('18000000000000005').merge('field' => 'live_comments')
    allow(Instagram::TestEventService).to receive(:new)

    perform_enqueued_jobs(only: Inclamo::Comments::EventsJob) do
      Webhooks::InstagramEventsJob.perform_now([{ 'id' => instagram_id, 'time' => Time.current.to_i, 'changes' => [live] }])
    end

    expect(Instagram::TestEventService).not_to have_received(:new)
    expect(Inclamo::Comment.count).to eq(0)
  end
end
