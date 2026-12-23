# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The readings beside the webhooks (docs/behavior/social-comments/spec.md, "A
# comment is received once", "Edits and deletions are followed"): what they
# find, and what a reading that was cut or refused must not do.
RSpec.describe Inclamo::Comments::Receiving::Poll do
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:instagram_id) { MetaCommentsStubs::INSTAGRAM_ID }
  let(:post_id) { "#{page_id}_10" }
  let(:account) { create(:account) }
  let(:direct_inbox) { connect_page(account) }
  let(:comment_account) { connected(:facebook, page_id) }
  let(:lamp) { facebook_post(post_id) }

  around { |example| with_comments_on { example.run } }

  before do
    Redis::Alfred.delete("inclamo:comments:instagram_name:#{instagram_id}")
    comment_account
  end

  after { travel_back }

  def connected(platform, external_id)
    traits = platform == :instagram ? [:instagram] : []
    create(:inclamo_comment_account, *traits, account: account, external_id: external_id, direct_inbox: direct_inbox, started_at: 2.days.ago).tap do |record|
      Inclamo::Comments::Mapping.create_inbox!(record)
    end
  end

  def facebook_post(id, at: 3.hours.ago, **more)
    { id: id, message: "Post #{id}", created_time: at.iso8601, updated_time: at.iso8601, status_type: 'added_photos',
      permalink_url: "https://www.facebook.com/#{id}", full_picture: "https://cdn.example.com/#{id}.jpg", is_published: true }.merge(more)
  end

  def stub_posts(*posts)
    stub_graph(:get, "#{page_id}/published_posts", { data: posts })
  end

  def stub_comments(id, *comments)
    stub_graph(:get, "#{id}/comments", { data: comments })
  end

  # A list with a second page.
  def first_page(*items)
    { data: items, paging: { cursors: { after: 'page-2' }, next: 'https://example.com/next' } }
  end

  def written(id, at: 5.minutes.ago, **more)
    facebook_comment(id: id, created_time: at.iso8601, **more)
  end

  # Each reading stands for a later one: a comment changed since a reading began
  # is left alone by it.
  def poll
    travel(5.minutes)
    described_class.new(Inclamo::CommentAccount.find(comment_account.id)).call
    comment_account.reload
  end

  def comment(id, platform = 'facebook')
    Inclamo::Comment.known(platform, id)
  end

  def deliver(id)
    value = { 'item' => 'comment', 'verb' => 'add', 'comment_id' => id, 'post_id' => post_id, 'parent_id' => post_id, 'message' => 'How much is the lamp?',
              'from' => { 'id' => '5000000000000001', 'name' => 'Jamie Example' }, 'created_time' => 5.minutes.ago.to_i }
    Inclamo::Comments::Receiving::Webhook.new('facebook', { 'id' => page_id, 'changes' => [{ 'field' => 'feed', 'value' => value }] }).call
  end

  describe 'comments' do
    before { stub_posts(lamp) }

    it 'no event brought are received, with their post and in the order they were written' do
      stub_comments(post_id, written('10_2', text: 'And in black?', at: 2.minutes.ago, parent: { id: '10_1' }), written('10_1'))

      expect(poll).to have_attributes(comments_read_at: be_present, posts_read_at: be_present, read_failures: 0, unread_since: nil)

      conversation = comment('10_1').thread.conversation
      expect(conversation.messages.reorder(:created_at).pluck(:content)).to eq(['How much is the lamp?', 'And in black?'])
      expect(comment('10_1').post).to have_attributes(caption: "Post #{post_id}", preview_url: "https://cdn.example.com/#{post_id}.jpg",
                                                      comments_read_at: be_present)
    end

    it 'a webhook brought are held once, in either order' do
      stub_comments(post_id, written('10_1'), written('10_2'))
      stub_graph(:get, post_id, lamp)

      deliver('10_1')
      poll
      deliver('10_2')
      poll

      expect(Inclamo::Comment.pluck(:external_id)).to contain_exactly('10_1', '10_2')
      expect(Message.incoming.count).to eq(2)
    end

    it 'of a store with old ones open no conversation and are counted, and the next new one opens one' do
      comment_account.update!(started_at: 10.minutes.ago)
      old = Array.new(12) { |n| written("10_#{n + 100}", at: (n + 1).days.ago) }
      stub_comments(post_id, *old)
      poll
      expect([Conversation.count, Inclamo::Comment.where(thread: nil).count]).to eq([0, 12])

      stub_comments(post_id, written('10_1', at: Time.current), *old)
      poll
      expect(Conversation.sole).to eq(comment('10_1').thread.conversation)
      expect(Inclamo::Comment.count).to eq(13)
    end

    it "of the store are the team's replies, and never incoming" do
      stub_comments(post_id, written('10_2', at: 3.minutes.ago, text: 'It is 49', from: { id: page_id, name: 'Example Store' }, parent: { id: '10_1' }),
                    written('10_1'))
      poll

      expect(comment('10_1').thread.conversation.messages.reorder(:created_at).pluck(:message_type)).to eq(%w[incoming outgoing])
    end

    it 'settle a reply of the helpdesk whose answer was lost' do
      stub_comments(post_id, written('10_1'))
      poll
      message = create(:message, account: account, inbox: comment_account.inbox, conversation: comment('10_1').thread.conversation, message_type: :outgoing,
                                 content: 'It is 49', status: :failed)
      action = Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'public_reply', message: message, content: 'It is 49')
      action.failed!(Inclamo::Comments::Error::Timeout.new)

      stub_comments(post_id, written('10_2', text: 'It is 49', from: { id: page_id, name: 'Example Store' }, parent: { id: '10_1' }), written('10_1'))
      poll

      expect(action.reload).to have_attributes(outcome: 'done', external_id: '10_2')
      expect(message.reload.status).to eq('sent')
      expect(comment('10_1').thread.conversation.messages.outgoing.count).to eq(1)
    end

    it 'without an author are not shown, and the account says so' do
      stub_comments(post_id, written('10_1', from: nil), written('10_2'))

      expect(poll.read_error).to eq('author_unknown')
      expect(comment('10_1')).to be_nil
      expect(comment('10_2').message).to be_present
      expect(I18n.exists?('inclamo.comments.errors.author_unknown', :uk)).to be(true)
    end

    it 'follow the platform: hidden and shown again, liked, edited' do
      stub_comments(post_id, written('10_1'))
      poll

      stub_comments(post_id, written('10_1', is_hidden: true, user_likes: true, message: 'How much is the big lamp?'))
      poll
      expect(comment('10_1')).to have_attributes(state: 'hidden', liked: true, text: 'How much is the big lamp?', edited_at: be_present)
      expect(comment('10_1').message.content).to end_with('(Edited)')

      stub_comments(post_id, written('10_1', is_hidden: false, message: 'How much is the big lamp?'))
      poll
      expect(comment('10_1')).to have_attributes(state: 'visible', liked: false)
    end

    it 'show what an event did not name, such as a sticker' do
      stub_comments(post_id, written('10_1', message: nil))
      poll
      stub_comments(post_id, written('10_1', message: nil, attachment: { type: 'sticker' }))
      poll

      expect(comment('10_1')).to have_attributes(attachment_type: 'sticker', edited_at: nil)
      expect(comment('10_1').message.content).to eq('This comment has a sticker. Open the post to see it.')
    end

    it 'changed in the helpdesk after the reading began are left to the next one' do
      stub_comments(post_id, written('10_1'))
      poll
      stub_request(:get, %r{/#{post_id}/comments\?}).to_return do
        travel(1.second)
        Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'hide').done!
        { status: 200, body: { data: [written('10_1', is_hidden: false)] }.to_json }
      end
      poll

      expect(comment('10_1').state).to eq('hidden')
    end
  end

  describe 'a comment that is gone' do
    before do
      # What Meta answers about it by its id.
      %w[10_1 10_2].each { |id| stub_graph(:get, id, graph_error(100, subcode: 33), status: 400) }
      stub_posts(lamp)
      stub_comments(post_id, written('10_1'), written('10_2'))
      poll
      stub_comments(post_id, written('10_2'))
    end

    it 'is taken for deleted after two complete readings in a row' do
      poll
      expect(comment('10_1')).to have_attributes(state: 'visible', text: 'How much is the lamp?')

      poll
      expect(comment('10_1')).to have_attributes(state: 'deleted_by_author', text: nil)
      expect(comment('10_1').message.content).to eq('Comment deleted')
      expect(comment('10_2')).to have_attributes(state: 'visible', missed_readings: 0)
    end

    it 'is not when the platform finds it by its id, or cannot be asked' do
      found = [{ body: written('10_1').to_json }, { status: 503, body: '' }, { body: written('10_1').to_json }]
      stub_request(:get, %r{/10_1\?}).to_return(*found)
      5.times { poll }

      expect(comment('10_1')).to have_attributes(state: 'visible', text: 'How much is the lamp?')
    end

    it 'is not when a reading between them holds it' do
      poll
      stub_comments(post_id, written('10_1'), written('10_2'))
      poll
      stub_comments(post_id, written('10_2'))
      poll

      expect(comment('10_1')).to have_attributes(state: 'visible', missed_readings: 1)
    end

    it 'is not after readings that were cut or refused, however many' do
      stub_request(:get, %r{/#{post_id}/comments\?}).to_return do |request|
        next { status: 500, body: '' } if graph_query(request).key?('after')

        { status: 200, body: first_page(written('10_2')).to_json }
      end
      3.times { poll }
      stub_graph(:get, "#{post_id}/comments", graph_error(10), status: 403)
      3.times { poll }

      expect(comment('10_1')).to have_attributes(state: 'visible', text: 'How much is the lamp?', missed_readings: 0)
    end

    it 'comes back when a later reading holds it after all' do
      2.times { poll }
      stub_comments(post_id, written('10_1'), written('10_2'))
      poll

      expect(comment('10_1')).to have_attributes(state: 'visible', text: 'How much is the lamp?')
      expect(comment('10_1').message).to have_attributes(content: 'How much is the lamp?', deleted: nil)
    end

    it 'keeps its text with a mark when the store deleted it from the helpdesk and the answer was lost' do
      action = Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'delete').failed!(Inclamo::Comments::Error::Timeout.new)
      2.times { poll }

      expect(action.reload.outcome).to eq('done')
      expect(comment('10_1')).to have_attributes(state: 'deleted_by_store', text: 'How much is the lamp?')
      expect(comment('10_1').message.content).to eq("How much is the lamp?\n\n(Deleted by the store)")
    end

    it 'loses its text when its author deletes it after a deletion here whose answer was lost and that never happened' do
      stub_comments(post_id, written('10_1'), written('10_2'))
      action = Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'delete').failed!(Inclamo::Comments::Error::Timeout.new)
      poll
      expect(action.reload).to have_attributes(outcome: 'refused', error_code: 'not_deleted')

      stub_comments(post_id, written('10_2'))
      2.times { poll }
      expect(comment('10_1')).to have_attributes(state: 'deleted_by_author', text: nil)
    end

    it 'is counted no more when it was only counted' do
      comment('10_2').update!(thread: nil, message: nil, text: nil, author_id: nil, author_name: nil)
      stub_comments(post_id)
      2.times { poll }

      expect(comment('10_2').state).to eq('deleted_by_author')
    end
  end

  describe 'the posts' do
    it 'are those of the last 30 days, to the end of the list, and those with a comment since' do
      old = facebook_post("#{page_id}_20", at: 40.days.ago)
      older = facebook_post("#{page_id}_30", at: 50.days.ago, updated_time: 2.hours.ago.iso8601)
      ad = create(:inclamo_comment_post, comment_account: comment_account, external_id: "#{page_id}_90", ad: true, active_at: 3.days.ago)
      quiet = create(:inclamo_comment_post, comment_account: comment_account, external_id: "#{page_id}_91", active_at: 31.days.ago)
      stub_request(:get, %r{/#{page_id}/published_posts\?}).to_return do |request|
        { status: 200, body: (graph_query(request).key?('after') ? { data: [old, older] } : first_page(lamp)).to_json }
      end
      stub_graph(:get, ad.external_id, facebook_post(ad.external_id, is_published: false, message: 'Lamps on sale'))
      read = [post_id, older[:id], ad.external_id].map { |id| stub_comments(id) }
      not_read = [old[:id], quiet.external_id].map { |id| stub_comments(id) }

      expect(poll.read_failures).to eq(0)

      expect(read).to all(have_been_requested.once)
      not_read.each { |request| expect(request).not_to have_been_requested }
      # A post nobody commented on has no card, and an ad stays one.
      expect(Inclamo::CommentPost.pluck(:external_id)).to contain_exactly(ad.external_id, quiet.external_id)
      expect(ad.reload).to have_attributes(caption: 'Lamps on sale', ad: true)
    end

    it 'have a fresh preview with each reading, and once a day when the list does not hold them' do
      travel_to(Time.current.beginning_of_day + 10.hours)
      ad = create(:inclamo_comment_post, comment_account: comment_account, external_id: "#{page_id}_90", ad: true, active_at: 1.day.ago)
      create(:inclamo_comment_post, comment_account: comment_account, external_id: post_id, preview_url: 'https://cdn.example.com/old.jpg')
      stub_posts(lamp)
      [post_id, ad.external_id].each { |id| stub_comments(id) }
      details = stub_graph(:get, ad.external_id, facebook_post(ad.external_id, is_published: false))

      2.times { poll }
      expect(details).to have_been_requested.once
      expect(Inclamo::CommentPost.pluck(:preview_url)).to contain_exactly("https://cdn.example.com/#{ad.external_id}.jpg", "https://cdn.example.com/#{post_id}.jpg")

      travel(1.day)
      poll
      expect(details).to have_been_requested.twice
    end

    it 'that are gone from the platform fail nothing' do
      create(:inclamo_comment_post, comment_account: comment_account, external_id: "#{page_id}_90", active_at: 1.day.ago)
      stub_posts
      stub_graph(:get, "#{page_id}_90/comments", graph_error(100, subcode: 33), status: 400)

      expect(poll).to have_attributes(read_failures: 0, comments_read_at: be_present)
    end
  end

  describe 'a failure' do
    let(:second_id) { "#{page_id}_20" }

    before do
      stub_posts(lamp, facebook_post(second_id, at: 5.hours.ago))
      stub_comments(second_id, written('20_1'))
    end

    it 'of one post does not keep the others from being read, and is shown after the second in a row with the time since when' do
      stub_graph(:get, "#{post_id}/comments", {}, status: 500)
      expect(poll).to have_attributes(read_failures: 1, unread_since: nil, read_error: 'platform_unreachable', comments_read_at: nil)
      since = comment_account.read_failing_since
      expect(comment('20_1')).to be_present

      expect(poll).to have_attributes(read_failures: 2, unread_since: since)

      stub_comments(post_id)
      expect(poll).to have_attributes(read_failures: 0, unread_since: nil, read_error: nil, comments_read_at: be_present)
    end

    it 'to answer several times in a row ends the reading, so that it does not wait for every post' do
      posts = Array.new(6) { |number| facebook_post("#{page_id}_3#{number}") }
      stub_posts(*posts)
      asked = posts.map { |post| stub_request(:get, %r{/#{post[:id]}/comments\?}).to_timeout }

      expect(poll.read_error).to eq('platform_unreachable')
      expect(asked.sum { |stub| WebMock::RequestRegistry.instance.times_executed(stub.request_pattern) }).to eq(3)
    end

    it "of the Page's sign-in or a throttle ends the reading at once" do
      { graph_error(190) => 'page_sign_in', graph_error(4) => 'platform_busy' }.each do |answer, code|
        stub_graph(:get, "#{post_id}/comments", answer, status: 400)

        expect(poll.read_error).to eq(code)
        expect(a_request(:get, %r{/#{second_id}/comments})).not_to have_been_made
      end
    end

    it 'of the list of posts still has the known ones read' do
      stub_comments(post_id, written('10_1'))
      poll
      stub_graph(:get, "#{page_id}/published_posts", graph_error(10), status: 403)
      stub_comments(post_id, written('10_1'), written('10_2'))

      expect(poll.read_error).to eq('permission_missing')
      expect(comment('10_2')).to be_present
    end

    it 'to save one comment is named in the log without its text, and keeps no other from being saved' do
      stub_comments(post_id, written('10_1'), written('10_2', from: { id: 'not an id', name: 'Robin Example' }, text: 'My words'))
      allow(Rails.logger).to receive(:warn)

      expect(poll.read_error).to eq('not_saved')

      expect(comment('10_1')).to be_present
      expect(Rails.logger).to have_received(:warn).with('[inclamo comments] comment 10_2 was not saved: ArgumentError')
      expect(Rails.logger).not_to have_received(:warn).with(/My words|Robin/)
    end

    it 'without the Page is a failure too' do
      comment_account.update!(direct_inbox: nil)

      expect(poll.read_error).to eq('page_not_connected')
    end
  end

  describe "an Instagram account's posts" do
    let(:comment_account) { connected(:instagram, instagram_id) }
    let(:media) { { id: '18100000000000001', caption: 'New lamp', media_product_type: 'FEED', timestamp: 3.hours.ago.iso8601, comments_count: 3 } }

    before do
      stub_graph(:get, instagram_id, { id: instagram_id, username: 'example.store' })
      stub_graph(:get, "#{instagram_id}/media", { data: [media, media.merge(id: '18100000000000002', comments_count: 0)] })
    end

    def said(id, at: 5.minutes.ago, **more)
      instagram_comment(id: id, timestamp: at.iso8601, **more)
    end

    it "are read with the replies, the store's own as the team's" do
      stub_graph(:get, '18100000000000002/comments', { data: [] })
      own = said('18000000000000002', at: 3.minutes.ago, text: 'Yes, it is', from: { id: '6900000000000009', username: 'example.store' },
                                      parent_id: '18000000000000001')
      stub_graph(:get, "#{media[:id]}/comments", { data: [said('18000000000000003', from: { id: '6000000000000002', username: 'robin.example' }),
                                                          said('18000000000000001', at: 6.minutes.ago, replies: { data: [own] })] })

      expect(poll.read_failures).to eq(0)

      expect(comment('18000000000000001', 'instagram').thread.conversation.messages.reorder(:created_at).map { |one| [one.message_type, one.content] })
        .to eq([['incoming', 'Is it in stock?'], ['outgoing', 'Yes, it is']])
      expect(Conversation.count).to eq(2)
      expect(a_request(:get, /fields=username/)).to have_been_made.once
    end

    it 'are asked for comments also when Instagram counts none, since it leaves out those under their ad' do
      stub_graph(:get, "#{media[:id]}/comments", { data: [] })
      stub_graph(:get, '18100000000000002/comments', { data: [said('18000000000000001')] })
      poll

      expect(comment('18000000000000001', 'instagram').post.external_id).to eq('18100000000000002')
    end
  end
end
