# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The calls for the comments under a TikTok account's own videos, as the
# reference of TikTok API for Business describes them, and what becomes of its
# errors.
RSpec.describe Inclamo::Comments::TiktokClient do
  include TiktokCommentsStubs

  around { |example| with_tiktok_comments { example.run } }

  let(:account) { create(:account) }
  let(:comment_account) { connect_tiktok(account) }
  let(:client) { comment_account.client }
  let(:video_id) { TiktokCommentsStubs::VIDEO_ID }
  let(:post) { create(:inclamo_comment_post, comment_account: comment_account, external_id: video_id) }
  let(:comment) { create(:inclamo_comment, :counted_only, post: post, external_id: '7310000000000000001') }
  let(:seen) { [] }

  def errors
    Inclamo::Comments::Error
  end

  describe 'posts' do
    it 'names the account, the token and the fields, and answers posts with the cursor of the next page' do
      stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video, has_more: true, cursor: 1_765_000_000_000), seen: seen)

      page = client.posts

      expect(seen.first.headers).to include('Access-Token' => TiktokCommentsStubs::ACCESS_TOKEN)
      expect(tiktok_query(seen.first)).to eq('business_id' => TiktokCommentsStubs::OPEN_ID, 'max_count' => '20',
                                             'fields' => '["item_id","media_type","thumbnail_url","share_url","caption","create_time"]')
      expect(page.after).to eq('1765000000000')
      expect(page.items.sole).to have_attributes(external_id: video_id, caption: 'Our new lamp', media_type: 'VIDEO', comments_count: nil,
                                                 permalink: "https://www.tiktok.com/@example.store/video/#{video_id}",
                                                 posted_at: be_within(1.minute).of(3.hours.ago))
    end

    it 'goes on past a page TikTok left empty, and never reads one page for ever' do
      pages = [tiktok_list(:videos, has_more: true, cursor: 5), tiktok_list(:videos, tiktok_video)]
      stub_tiktok(:get, 'business/video/list') { pages.shift }
      expect(client.posts.items.size).to eq(1)

      stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, has_more: true, cursor: 5))
      expect { client.posts(after: '5') }.to raise_error(errors::InvalidResponse)
    end

    it 'reads one post by its id, and says when TikTok has none' do
      stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video), seen: seen)

      expect(client.post(video_id).caption).to eq('Our new lamp')
      expect(tiktok_query(seen.first)).to include('filters' => %({"video_ids":["#{video_id}"]}))
      expect { client.post('7300000000000000009') }.to raise_error(errors::NotFound)
    end
  end

  describe 'comments' do
    it 'reads every page with the replies that come along, and marks what the account wrote itself' do
      reply = tiktok_comment(id: 7_310_000_000_000_000_002, owner: true, parent_comment_id: '7310000000000000001', text: 'It is 49 pounds')
      first = tiktok_comment(replies: 1, reply_list: [reply], liked: true)
      hidden = tiktok_comment(id: '7310000000000000003', status: 'HIDDEN', display_name: '', text: '', image_url: 'https://p16.example.com/comment.jpg')
      pages = [tiktok_list(:comments, first, has_more: true, cursor: 30), tiktok_list(:comments, hidden)]
      stub_tiktok(:get, 'business/comment/list', seen: seen) { pages.shift }

      reading = client.comments(video_id)

      expect(reading).to have_attributes(complete: true, error: nil)
      expect(seen.map { |request| tiktok_query(request)['cursor'] }).to eq([nil, '30'])
      expect(tiktok_query(seen.first)).to include('video_id' => video_id, 'include_replies' => 'true', 'sort_field' => 'create_time', 'max_count' => '30')
      expect(reading.comments.map(&:external_id)).to eq(%w[7310000000000000001 7310000000000000002 7310000000000000003])
      expect(reading.comments[0]).to have_attributes(author_id: TiktokCommentsStubs::COMMENTER_ID, author_name: 'Jamie Example', hidden: false, liked: true,
                                                     parent_external_id: nil, post_external_id: video_id, written_at: be_within(1.minute).of(5.minutes.ago))
      expect(reading.comments[1]).to have_attributes(author_id: TiktokCommentsStubs::OPEN_ID, parent_external_id: '7310000000000000001')
      expect(reading.comments[2]).to have_attributes(author_name: 'jamie.example', hidden: true, text: nil, attachment_type: 'photo')
    end

    it 'asks for the rest of the replies where TikTok sent only some' do
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(replies: 2, reply_list: [tiktok_comment(id: '7310000000000000002')])))
      stub_tiktok(:get, 'business/comment/reply/list',
                  tiktok_list(:comments, tiktok_comment(id: '7310000000000000002'), tiktok_comment(id: '7310000000000000004')), seen: seen)

      reading = client.comments(video_id)

      expect(tiktok_query(seen.sole)).to include('comment_id' => '7310000000000000001', 'video_id' => video_id)
      expect(reading.complete).to be(true)
      expect(reading.comments.map(&:external_id)).to eq(%w[7310000000000000001 7310000000000000002 7310000000000000004])
    end

    it 'is not complete when a page is refused, when replies are out of reach, or when TikTok no longer keeps the order' do
      pages = [tiktok_answer(tiktok_list(:comments, tiktok_comment, has_more: true, cursor: 30)), tiktok_answer(code: 50_000, message: 'Failed')]
      stub_request(:get, %r{/business/comment/list/}).to_return(*pages)
      expect(client.comments(video_id)).to have_attributes(complete: false, error: be_a(errors::Unavailable), comments: have_attributes(size: 1))

      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(status: 'HIDDEN', replies: 1)))
      expect(client.comments(video_id)).to have_attributes(complete: false, error: nil)

      stub_const('Inclamo::Comments::Tiktok::PostReading::IN_ORDER', 1)
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment, tiktok_comment(id: '7310000000000000005')))
      expect(client.comments(video_id).complete).to be(false)
    end

    it 'takes an answer without a list for no answer, since a comment missing from a complete reading counts as deleted' do
      stub_tiktok(:get, 'business/comment/list', {})
      expect { client.comments(video_id) }.to raise_error(errors::InvalidResponse)

      stub_tiktok(:get, 'business/comment/list', { has_more: false })
      expect(client.comments(video_id)).to have_attributes(comments: [], complete: true)
    end

    it 'reads one comment under its post, and does not take a list without it for its end' do
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment), seen: seen)

      expect(client.comment('7310000000000000001', post_id: video_id).author_name).to eq('Jamie Example')
      expect(tiktok_query(seen.first)).to include('video_id' => video_id, 'comment_ids' => '["7310000000000000001"]')
      expect { client.comment('7310000000000000009', post_id: video_id) }.to raise_error(errors::InvalidResponse)
      expect { client.comment('7310000000000000009') }.to raise_error(errors::NotFound)
    end

    it "keeps a commenter's id in letters the helpdesk takes, and knows nobody where TikTok does not say whose comment it is" do
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(owner: nil)))

      expect(client.comments(video_id).comments.sole.author_id).to be_nil
      expect(described_class.author_id('some one else')).to match(/\A[0-9a-f]{64}\z/)
      expect(described_class.author_id('')).to be_nil
    end
  end

  describe 'actions' do
    before { comment }

    it 'answers under the comment and gives the id of the reply' do
      stub_tiktok(:post, 'business/comment/reply/create', { comment_id: '7310000000000000008', text: 'It is 49 pounds' }, seen: seen)

      expect(client.reply(comment.external_id, 'It is 49 pounds')).to eq('7310000000000000008')
      expect(tiktok_json(seen.sole)).to eq('business_id' => TiktokCommentsStubs::OPEN_ID, 'video_id' => video_id, 'comment_id' => comment.external_id,
                                           'text' => 'It is 49 pounds')
    end

    it 'hides, shows, likes, takes a like back and deletes' do
      %w[hide like delete].each { |name| stub_tiktok(:post, "business/comment/#{name}", {}, seen: seen) }

      %i[hide show like unlike delete].each { |action| expect(client.public_send(action, comment.external_id)).to be(true) }

      expect(seen.map { |request| tiktok_json(request).values_at('comment_id', 'video_id', 'action') }).to eq(
        [[comment.external_id, video_id, 'HIDE'], [comment.external_id, video_id, 'UNHIDE'], [comment.external_id, nil, 'LIKE'],
         [comment.external_id, nil, 'UNLIKE'], [comment.external_id, nil, nil]]
      )
    end

    it 'tells a refusal from a call nobody knows the end of' do
      { 40_002 => errors::Refused, 40_001 => Inclamo::Comments::Tiktok::ScopeMissing, 40_007 => errors::NotFound, 40_016 => errors::Throttled,
        50_000 => errors::Unavailable, 20_001 => errors::InvalidResponse }.each do |code, error|
        forget_tiktok
        stub_tiktok(:post, 'business/comment/hide', {}, code: code, message: 'Words of TikTok')
        expect { client.hide(comment.external_id) }.to raise_error(an_instance_of(error).and(having_attributes(code: code, reason: 'Words of TikTok')))
      end

      stub_request(:post, %r{/business/comment/hide/}).to_timeout
      expect { client.hide(comment.external_id) }.to raise_error { |error| expect(error).to be_outcome_unknown }
      stub_tiktok(:post, 'business/comment/hide', {}, code: 40_002)
      expect { client.hide(comment.external_id) }.to raise_error { |error| expect(error).not_to be_outcome_unknown }
    end

    it 'calls an endpoint no more for a while once TikTok says its limit was passed' do
      stub = stub_tiktok(:post, 'business/comment/hide', {}, code: 40_100)

      2.times { expect { client.hide(comment.external_id) }.to raise_error(errors::Throttled) }

      expect(stub).to have_been_requested.once
    end
  end

  describe 'the access token' do
    before { comment }

    it 'renews a token TikTok refused and makes the call again, once' do
      tokens = []
      stub_request(:post, %r{/business/comment/hide/}).to_return do |request|
        tokens << request.headers['Access-Token']
        tiktok_answer(code: tokens.size == 1 ? 40_105 : 0)
      end
      stub_tiktok(:post, 'tt_user/oauth2/refresh_token', tiktok_grant)

      expect(client.hide(comment.external_id)).to be(true)

      expect(tokens).to eq([TiktokCommentsStubs::ACCESS_TOKEN, 'act.new-access-token-for-specs'])
      expect(comment_account.authorization.reload.access_token).to eq('act.new-access-token-for-specs')
    end

    it 'gives up when the owner took the authorization back, and the account stops with a reason and a time' do
      stub_tiktok(:post, 'business/comment/hide', {}, code: 40_105)
      stub_tiktok(:post, 'tt_user/oauth2/refresh_token', {}, code: 40_107)

      expect { client.hide(comment.external_id) }.to raise_error(Inclamo::Comments::Tiktok::SignInNeeded)

      expect(comment_account.reload).to have_attributes(stopped_reason: 'authorization_revoked', stopped_at: be_within(1.minute).of(Time.current))
      expect(comment_account.authorization.reload).to have_attributes(access_token: nil, refresh_token: nil)
      expect { comment_account.client }.to raise_error(Inclamo::Comments::Tiktok::NotConnected)
    end

    it 'is never printed or logged' do
      logged = []
      %i[debug info warn error].each { |level| allow(Rails.logger).to(receive(level)) { |text = nil, &block| logged << (text || block&.call).to_s } }
      stub_tiktok(:post, 'business/comment/hide', {}, code: 40_105)
      stub_tiktok(:post, 'tt_user/oauth2/refresh_token', {}, code: 50_000)

      expect { client.hide(comment.external_id) }.to raise_error(errors::Unreachable)

      printed = [client.inspect, comment_account.authorization.inspect, *logged].join("\n")
      expect(printed).not_to match(/act\.|rft\.|#{TiktokCommentsStubs::APP_SECRET}/)
    end
  end
end
