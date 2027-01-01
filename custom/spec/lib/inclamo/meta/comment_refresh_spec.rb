# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# New comments without any notice of Meta's.
RSpec.describe Inclamo::Meta::CommentRefresh do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let!(:page) { set_up_comments(inbox) }
  let(:at) { MetaCommentStubs::WRITTEN_AT }
  let(:question) { facebook_comment('1001_1') }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
  end

  def refresh(setup = page, force: true, **)
    described_class.call(setup, force: force, **)
    setup.reload
  end

  def states(setup = page)
    setup.comments.order(:external_id).pluck(:external_id, :state).to_h
  end

  it 'takes in the new comments of every post it is shown, and says when it asked' do
    stub_facebook_posts(facebook_post(comments: [question, facebook_comment('1001_0', at: page.activated_at - 1.hour)]),
                        facebook_post('1002', comments: [facebook_comment('1002_1', by: nil)]), facebook_post('1003'))

    freeze_time do
      refresh
      expect(page).to have_attributes(refreshed_at: Time.current, refresh_problem: nil)
    end

    expect(states).to eq('1001_1' => 'visible', '1002_1' => 'visible')
    refresh
    expect(page.comments.count).to eq(2)
  end

  it "reads Instagram's comments and the replies under them" do
    instagram = set_up_comments(inbox, network: 'instagram')
    reply = instagram_comment('2', by: MetaCommentStubs::INSTAGRAM_BOB, text: '@example.boots and in blue?', at: at + 1.minute)
    stub_instagram_media(instagram_media(comments: [instagram_comment('1', at: instagram.activated_at - 1.day, replies: [reply])]))

    refresh(instagram)

    expect(instagram.comments.waiting.pluck(:external_id)).to eq(['2'])
    expect(page.comments.count).to eq(0)
  end

  describe 'without access' do
    it 'reads nothing and says what stands in the way' do
      without = { 'permission' => token_answer(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS), 'reconnect' => token_answer(is_valid: false) }
      without.each do |problem, answer|
        Redis::Alfred.with { |redis| redis.scan_each(match: 'inclamo:meta:grants:*').to_a }.each { |key| Redis::Alfred.delete(key) }
        stub_grants(answer: answer)
        expect(refresh).to have_attributes(refresh_problem: problem, refreshed_at: be_present)
      end
      expect(a_request(:get, /published_posts/)).not_to have_been_made
      expect(inbox.channel).not_to be_reauthorization_required
    end

    it 'waits where only answering is not allowed: the comments come in all the same' do
      stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['pages_manage_engagement'])
      stub_facebook_posts(facebook_post(comments: [question]))

      expect(refresh.refresh_problem).to be_nil
      expect(states.keys).to eq(['1001_1'])
    end

    it 'leaves the comments of one account out of it when only another has the access' do
      other = set_up_comments(create_page_inbox(create(:account), token: 'other-token-for-specs'))
      stub_grants('other-token-for-specs', scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)
      stub_facebook_posts(facebook_post(comments: [question]))

      [page, other].each { |setup| refresh(setup) }

      expect(states.keys).to eq(['1001_1'])
      expect(other).to have_attributes(refresh_problem: 'permission', comments: [])
      expect(a_request(:any, /graph\.facebook\.com/).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })).not_to have_been_made
    end
  end

  describe 'when Meta does not answer' do
    it 'says so and keeps what is there, until it answers again' do
      take_comments(page, remote_comment('1001_1'))
      { [400, 4] => 'rate_limited', [500, 2] => 'unavailable', [400, 190] => 'reconnect' }.each do |(status, code), problem|
        stub_meta_error("#{MetaStubs::PAGE_ID}/published_posts", code, status: status)
        expect(refresh.refresh_problem).to eq(problem)
      end
      expect(states).to eq('1001_1' => 'visible')

      stub_facebook_posts(facebook_post(comments: [question]))
      expect(refresh.refresh_problem).to be_nil
    end

    it 'says so also when it did not say what the access allows' do
      stub_grants(answer: meta_error(2), status: 500)

      expect(refresh).to have_attributes(refresh_problem: 'unavailable', refreshed_at: be_present)
    end

    it 'has the newest posts for enough when it stops at the older ones' do
      take_comments(page, remote_comment('1005_1'), publication: comment_publication(page, '1005'))
      stub_facebook_posts(facebook_post(comments: [question]))
      stub_meta_error('100000000000001_1005', 4)

      expect(refresh.refresh_problem).to be_nil
      expect(states).to eq('1001_1' => 'visible', '1005_1' => 'visible')
    end

    it 'does not raise when there is no time left' do
      expect(refresh(deadline: Inclamo::Meta::Deadline.new(0)).refresh_problem).to eq('unavailable')
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'logs its code, without a token, a text or a name' do
      take_comments(page, remote_comment('1001_1', text: 'A private matter'))
      stub_meta_error("#{MetaStubs::PAGE_ID}/published_posts", 190, subcode: 460)

      log = everything_logged { refresh }

      expect(log).to include("comments of facebook:#{MetaStubs::PAGE_ID} were not all read. Meta: reconnect 190 460")
      expect(log).not_to match(/token-for-specs|Refused for specs/)
    end
  end

  describe 'the older publications' do
    # Each with a comment that is known and a new one.
    def older(*ids)
      ids.each do |id|
        stub_meta("#{MetaStubs::PAGE_ID}_#{id}", facebook_post(id, comments: [facebook_comment("#{id}_9"), facebook_comment("#{id}_1")]))
      end
    end

    it 'are those somebody talks under, those the team bound something to and the Reels, unless they were shown' do
      take_comments(page, remote_comment('1001_1'))
      take_comments(page, remote_comment('1005_1'), publication: comment_publication(page, '1005'))
      bind_publication(account, "#{MetaStubs::PAGE_ID}_1006", url: 'https://example.com/boots')
      bind_publication(account, "#{MetaStubs::PAGE_ID}_1007")
      bind_publication(create(:account), "#{MetaStubs::PAGE_ID}_1008", url: 'https://example.com/boots')
      reel = { id: '900', post_id: '1009', created_time: meta_time(at), permalink_url: '/reel/900', published: true }
      stub_facebook_posts(facebook_post(comments: [question]), reels: [reel, reel.merge(id: '901', post_id: '1001')])
      older('1005', '1006', '1009')

      refresh

      expect(states.keys).to eq(%w[1001_1 1005_1 1005_9 1006_1 1006_9 1009_1 1009_9])
      expect(reads_of("#{MetaStubs::PAGE_ID}_1001")).not_to have_been_made
    end

    it 'are the ten that something happened under last' do
      take_comments(page, remote_comment('1001_1'), publication: comment_publication(page, '1001'))
      (2001..2012).each do |id|
        take_comments(page, remote_comment("#{id}_1", at: at + id.minutes), publication: comment_publication(page, id.to_s))
      end
      stub_facebook_posts
      older(*(2003..2012).map(&:to_s))

      refresh

      expect(page.refresh_problem).to be_nil
      expect(states.keys.grep(/_9\z/)).to eq((2003..2012).map { |id| "#{id}_9" })
    end

    it 'go on after one that Meta refuses' do
      %w[1005 1006].each { |id| take_comments(page, remote_comment("#{id}_1"), publication: comment_publication(page, id)) }
      stub_facebook_posts
      stub_meta_error('100000000000001_1006', 10)
      older('1005')

      refresh

      expect(states.keys).to eq(%w[1005_1 1005_9 1006_1])
    end

    it 'go on after one that Meta fails on' do
      (1005..1007).each { |id| take_comments(page, remote_comment("#{id}_1", at: at - id.minutes), publication: comment_publication(page, id.to_s)) }
      stub_facebook_posts
      stub_meta_error('100000000000001_1005', 1, status: 500)
      older('1006', '1007')

      expect(refresh.refresh_problem).to be_nil
      expect(states.keys).to eq(%w[1005_1 1006_1 1006_9 1007_1 1007_9])
    end

    it 'are read without the Reels when Meta refuses those' do
      take_comments(page, remote_comment('1005_1'), publication: comment_publication(page, '1005'))
      stub_facebook_posts
      stub_meta_error("#{MetaStubs::PAGE_ID}/video_reels", 10)
      older('1005')

      expect(refresh.refresh_problem).to be_nil
      expect(states.keys).to eq(%w[1005_1 1005_9])
    end
  end

  describe 'a stored comment that is not shown any more' do
    before { take_comments(page, *(1..7).map { |number| remote_comment("1001_#{number}", at: at + number.minutes) }) }

    it 'is removed when Meta says that it is gone, and only then' do
      stub_facebook_posts(facebook_post(comments: (3..7).map { |number| facebook_comment("1001_#{number}", at: at + number.minutes) }))
      stub_gone('1001_1')
      stub_meta('1001_2', facebook_comment('1001_2', at: at + 2.minutes, hidden: true))

      refresh

      expect(states).to include('1001_1' => 'deleted', '1001_2' => 'hidden', '1001_3' => 'visible')
      expect(reads_of('1001_3')).not_to have_been_made
    end

    it 'is one of five asked for in a refresh, the others being next' do
      stub_facebook_posts(facebook_post)
      asked = []
      (1..7).each do |number|
        stub_request(:get, %r{/1001_#{number}\?}).to_return do
          asked << number
          { status: 200, body: facebook_comment("1001_#{number}", at: at + number.minutes).to_json }
        end
      end

      2.times { travel_to(1.minute.from_now) { refresh } }
      expect(asked.size).to eq(10)
      expect(asked.uniq).to match_array(1..7)
      expect(states.values.uniq).to eq(['visible'])
    end

    it 'is not missed where Meta showed only a part, further back than that' do
      page.posts.sole.update!(read_until: 1.hour.ago)
      shown = [facebook_comment('1001_7', at: at + 7.minutes), facebook_comment('1001_5', at: at + 5.minutes)]
      stub_facebook_posts(facebook_post(comments: shown, more: 'OLDER'))
      stub_gone('1001_6')

      refresh

      expect(states.select { |_, state| state == 'deleted' }.keys).to eq(['1001_6'])
      expect(reads_of('1001_4')).not_to have_been_made
    end

    it 'stays when Meta does not say' do
      stub_facebook_posts(facebook_post)
      (1..7).each { |number| stub_meta_error("1001_#{number}", 2, status: 500) }

      refresh

      expect(page.refresh_problem).to be_nil
      expect(states.values.uniq).to eq(['visible'])
      expect(a_request(:get, %r{/1001_\d\?})).to have_been_made.once
    end

    it 'goes with a publication that is deleted' do
      stub_facebook_posts
      stub_gone('100000000000001_1001')
      (1..7).each { |number| stub_gone("1001_#{number}") }

      refresh
      expect(states.values.count('deleted')).to eq(5)
      refresh
      expect(states.values.uniq).to eq(['deleted'])

      WebMock.reset_executed_requests!
      refresh
      expect(reads_of('100000000000001_1001')).not_to have_been_made
    end
  end

  # Meta answers the same for a comment that was deleted and for one it does not
  # show to this access any more.
  describe 'when Meta shows no comment of a shopper at all' do
    let(:post) { '100000000000001_1001' }

    before { take_comments(page, *(1..7).map { |number| remote_comment("1001_#{number}", at: at + number.minutes) }) }

    # `counted`: how many comments Meta says there are.
    def nothing_shown(counted)
      stub_facebook_posts(facebook_post)
      (1..7).each { |number| stub_gone("1001_#{number}") }
      stub_meta(post, { id: post, comments: { data: [], summary: { total_count: counted }.compact } })
    end

    it 'keeps them all while Meta counts them or does not say, and says that it is not let to read them' do
      [7, nil].each do |counted|
        nothing_shown(counted)
        3.times { refresh }

        expect(states.values.uniq).to eq(['visible'])
        expect(page.comments.pluck(:text).uniq).to eq(['How much?'])
        expect(page.refresh_problem).to eq('permission')
      end

      stub_facebook_posts(facebook_post(comments: (1..7).map { |number| facebook_comment("1001_#{number}", at: at + number.minutes) }.reverse))
      expect(refresh.refresh_problem).to be_nil
    end

    it 'removes them when Meta counts none' do
      nothing_shown(0)

      expect(refresh.refresh_problem).to be_nil
      expect(states.values.count('deleted')).to eq(5)
    end

    it 'keeps them also while it shows those of others under another post, as of people with a role in the app' do
      nothing_shown(8)
      own = facebook_comment('1001_8', by: MetaCommentStubs::STORE)
      stub_facebook_posts(facebook_post(comments: [own]), facebook_post('1002', comments: [facebook_comment('1002_1')]))

      expect(refresh.refresh_problem).to be_nil
      expect(states.values.uniq).to eq(['visible'])

      # The store's own comment is the only one left.
      stub_meta(post, { id: post, comments: { data: [], summary: { total_count: 1 } } })
      refresh
      expect(states.values.count('deleted')).to eq(5)
      stub_meta(post, { id: post })
      refresh
      expect(states.values.count('deleted')).to eq(7)
    end

    it 'keeps them when Meta does not answer how many there are' do
      nothing_shown(7)
      stub_meta_error(post, 2, status: 500)

      expect(refresh.refresh_problem).to eq('unavailable')
      expect(states.values.uniq).to eq(['visible'])
    end

    it 'keeps the comments of an Instagram account too, with the replies under them' do
      instagram = set_up_comments(inbox, network: 'instagram')
      take_comments(instagram, remote_comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    remote_comment('2', by: MetaCommentStubs::INSTAGRAM_STORE, at: at + 1.minute, parent_id: '1'))
      stub_instagram_media(instagram_media)
      stub_gone('1')
      stub_meta(MetaCommentStubs::MEDIA, { id: MetaCommentStubs::MEDIA, comments_count: 2 })

      expect(refresh(instagram).refresh_problem).to eq('permission')
      expect(states(instagram)).to eq('1' => 'visible', '2' => 'visible')

      stub_meta(MetaCommentStubs::MEDIA, { id: MetaCommentStubs::MEDIA, comments_count: 0 })
      expect(refresh(instagram).refresh_problem).to be_nil
      expect(states(instagram).values.uniq).to eq(['deleted'])
    end
  end

  it 'reads on past a comment that is known, back to where a refresh has read everything' do
    stub_facebook_posts(facebook_post(comments: [question]))
    refresh
    later = 10.minutes.from_now.change(usec: 0)
    early = (1..5).map { |number| facebook_comment("1001_1#{number}", by: ["80#{number}", "Shopper #{number}"], at: later + number.seconds) }
    # The helpdesk's own reply is stored at once, whatever was written before it.
    reply = { by: MetaCommentStubs::STORE, text: '80 euros', at: later + 10.seconds }
    travel_to(later + 10.seconds) { take_comments(page, remote_comment('1001_20', **reply, parent_id: '1001_1')) }
    late = (1..24).map { |number| facebook_comment("1001_3#{number}", at: later + 1.minute + number.seconds) }
    stub_facebook_posts(facebook_post(comments: [*late.reverse, facebook_comment('1001_20', **reply, under: question)], more: 'OLDER'))
    stub_meta('100000000000001_1001/comments', { data: [*early.reverse, question], paging: meta_paging(nil) }, after: 'OLDER')

    travel_to(later + 5.minutes) { refresh }

    expect(states.keys).to include(*early.pluck(:id))
    expect(page.comments.count).to eq(31)

    WebMock.reset_executed_requests!
    travel_to(later + 10.minutes) { refresh }
    expect(reads_of('100000000000001_1001/comments')).not_to have_been_made
  end

  describe "what Instagram's list does not show" do
    let!(:instagram) { set_up_comments(inbox, network: 'instagram') }
    let(:media) { MetaCommentStubs::MEDIA }
    let(:newer) { (1..25).map { |number| instagram_comment("2#{number}", by: ["70#{number}", "shopper.#{number}"], at: at + number.minutes) } }
    let(:first) { instagram_comment('100') }
    let(:alice) { MetaCommentStubs::INSTAGRAM_ALICE }

    # Alice asked first, and 25 other shoppers have asked since.
    before do
      stub_instagram_media(instagram_media(comments: newer.reverse, more: 'OLDER'))
      stub_meta("#{media}/comments", { data: [first], paging: meta_paging(nil) }, after: 'OLDER')
      refresh(instagram)
      stub_meta('100', first)
      WebMock.reset_executed_requests!
    end

    it 'comes in all the same: an answer of the store far down, and what the shopper said to it' do
      answer = instagram_comment('101', by: MetaCommentStubs::INSTAGRAM_STORE, text: '@alice.a 80 euros', at: at + 1.hour)
      reply = instagram_comment('102', text: '@example.boots and in size 38?', at: at + 2.hours)
      stub_meta('100', instagram_comment('100', replies: [answer, reply]))

      refresh(instagram)

      expect(instagram.refresh_problem).to be_nil
      expect(stored_comment(instagram, '100').answered_at).to eq(at + 1.hour)
      expect(stored_comment(instagram, '102')).to have_attributes(kind: 'question', answered_at: nil, text: '@example.boots and in size 38?')
      expect(reads_of("#{media}/comments")).not_to have_been_made
    end

    it 'is removed when it was deleted, though Meta has a further page' do
      stub_instagram_media(instagram_media(comments: newer.reverse.reject { |one| one[:id] == '213' }, more: 'OLDER'))
      stub_gone('213')

      refresh(instagram)

      expect(states(instagram).select { |_, state| state == 'deleted' }.keys).to eq(['213'])
      expect(stored_comment(instagram, '213').text).to be_nil
    end

    it 'is read five discussions at a time, each in its turn, those somebody spoke in lately before the quiet ones' do
      (301..307).each { |number| take_comments(instagram, remote_comment(number.to_s, by: ["6#{number}", "s.#{number}"], at: at - number.minutes)) }
      asked = []
      ['100', *(301..307).map(&:to_s)].each do |id|
        stub_request(:get, %r{/#{id}\?}).to_return do
          asked << id
          replies = instagram.comments.where(parent_external_id: id).map { |one| instagram_comment(one.external_id, at: one.written_at) }
          { status: 200, body: instagram_comment(id, at: stored_comment(instagram, id).written_at, replies: replies).to_json }
        end
      end

      2.times { |time| travel_to((time + 1).minutes.from_now) { refresh(instagram) } }
      expect(asked.size).to eq(10)
      expect(asked.uniq).to contain_exactly('100', *(301..307).map(&:to_s))

      # The store answered one of them from the helpdesk a moment ago.
      travel_to(1.hour.from_now) do
        take_comments(instagram, remote_comment('400', by: MetaCommentStubs::INSTAGRAM_STORE, at: Time.current, parent_id: '304'))
      end
      asked.clear
      travel_to(61.minutes.from_now) { refresh(instagram) }
      expect(asked.first).to eq('304')
    end

    it 'is read also where only the replies are stored, the first comment being from before the setup' do
      old = instagram.activated_at - 1.day
      take_comments(instagram, remote_comment('502', by: alice, at: at, parent_id: '500', parent_author_id: MetaStubs::INSTAGRAM_ID))
      stub_meta('500', instagram_comment('500', by: MetaCommentStubs::INSTAGRAM_STORE, at: old,
                                                replies: [instagram_comment('502'), instagram_comment('503', text: 'Hello?', at: at + 1.minute)]))

      refresh(instagram)

      expect(stored_comment(instagram, '503')).to have_attributes(kind: 'question', text: 'Hello?')
      expect(stored_comment(instagram, '500')).to be_nil

      stub_gone('500')
      travel_to(1.day.from_now) { refresh(instagram) }
      expect(states(instagram)).to include('502' => 'deleted', '503' => 'deleted')
      expect(states(instagram)).not_to include('500')
    end

    it 'has a reply for missing only where Meta shows all the replies under its comment' do
      replies = (1..3).map { |number| instagram_comment("60#{number}", at: at + number.minutes) }
      take_comments(instagram, *replies.map { |one| remote_comment(one[:id], by: alice, at: at + 1.minute, parent_id: '225') })
      root = ->(**facts) { instagram_comment('225', by: ['7025', 'shopper.25'], at: at + 25.minutes, replies: [replies.first], **facts) }
      replies.each { |one| stub_gone(one[:id]) }
      stub_meta('225/replies', { data: [], paging: meta_paging('MORE') }, after: 'REPLIES')

      stub_instagram_media(instagram_media(comments: [root.call(more_replies: 'REPLIES'), *newer.reverse.drop(1)], more: 'OLDER'))
      refresh(instagram)
      expect(states(instagram)).to include('601' => 'visible', '602' => 'visible', '603' => 'visible')

      stub_instagram_media(instagram_media(comments: [root.call, *newer.reverse.drop(1)], more: 'OLDER'))
      refresh(instagram)
      expect(states(instagram)).to include('601' => 'visible', '602' => 'deleted', '603' => 'deleted')
    end

    it 'has a reply under an older comment for missing too' do
      take_comments(instagram, *%w[601 602].map { |id| remote_comment(id, by: alice, at: at + 1.minute, parent_id: '100') })
      stub_meta('100', instagram_comment('100', replies: [instagram_comment('601', at: at + 1.minute)]))
      stub_gone('602')

      refresh(instagram)

      expect(states(instagram)).to include('100' => 'visible', '601' => 'visible', '602' => 'deleted')
    end
  end

  describe 'a look for a reply of unknown outcome' do
    let(:sent_at) { 1.minute.ago }
    let(:post) { '100000000000001_1001' }

    def unknown_reply(comment)
      comment.actions.create!(operation_id: 'one', kind: 'reply', text: '80 euros', state: 'unknown', created_at: sent_at, updated_at: sent_at)
    end

    def look(comment, **)
      described_class.look_for_reply(comment, **)
    end

    it 'reads that very post, also while somebody else is at the source, and says that the reply is not there' do
      take_comments(page, remote_comment('1001_1'))
      action = unknown_reply(stored_comment(page, '1001_1'))
      Redis::Alfred.set("inclamo:meta:comments:#{page.id}", 'someone', nx: true, ex: 60)
      stub_meta(post, facebook_post(comments: [question]))

      expect(look(stored_comment(page, '1001_1'))).to be(true)

      expect(action.reload.state).to eq('unknown')
      expect(reads_of(post)).to have_been_made.once
      expect(a_request(:get, /published_posts/)).not_to have_been_made
    ensure
      Redis::Alfred.delete("inclamo:meta:comments:#{page.id}")
    end

    it 'settles the reply when it is there' do
      take_comments(page, remote_comment('1001_1'))
      action = unknown_reply(stored_comment(page, '1001_1'))
      own = facebook_comment('1001_2', by: MetaCommentStubs::STORE, text: '80 euros', at: sent_at + 1.second, under: question)
      stub_meta(post, facebook_post(comments: [own, question]))

      expect(look(stored_comment(page, '1001_1'))).to be(true)

      expect(action.reload).to have_attributes(state: 'done', external_id: '1001_2')
      expect(look(stored_comment(page, '1001_1'))).to be(true)
      expect(reads_of(post)).to have_been_made.once
    end

    it 'has seen nothing when Meta does not answer, shows no comments to this access, or not those from back then' do
      take_comments(page, remote_comment('1001_1'))
      unknown_reply(stored_comment(page, '1001_1'))
      not_seen = -> { expect(look(stored_comment(page, '1001_1'))).to be(false) }

      stub_meta_error(post, 2, status: 500)
      not_seen.call
      later = facebook_comment('1001_9', at: Time.current)
      stub_meta(post, facebook_post(comments: [later], more: 'OLDER'))
      stub_meta("#{post}/comments", { data: [later], paging: meta_paging('OLDEST') }, after: 'OLDER')
      not_seen.call
      expect(look(stored_comment(page, '1001_1'), deadline: Inclamo::Meta::Deadline.new(0))).to be(false)
      stub_grants(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)
      Redis::Alfred.with { |redis| redis.scan_each(match: 'inclamo:meta:grants:*').to_a }.each { |key| Redis::Alfred.delete(key) }
      not_seen.call
    end

    it 'reads far enough back also under a post whose comments were never read to the end' do
      take_comments(page, remote_comment('1001_1'))
      unknown_reply(stored_comment(page, '1001_1'))
      stub_meta(post, facebook_post(comments: [facebook_comment('1001_9', at: Time.current)], more: 'OLDER'))
      stub_meta("#{post}/comments", { data: [facebook_comment('1001_8', at: 1.hour.ago)], paging: meta_paging('OLDEST') }, after: 'OLDER')

      expect(look(stored_comment(page, '1001_1'))).to be(true)
    end

    it 'reads the discussion on Instagram, where the reply stands under the first comment' do
      instagram = set_up_comments(inbox, network: 'instagram')
      take_comments(instagram, remote_comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    remote_comment('2', by: MetaCommentStubs::INSTAGRAM_BOB, parent_id: '1', named: ['example.boots']))
      unknown_reply(stored_comment(instagram, '2'))
      bobs = instagram_comment('2', by: MetaCommentStubs::INSTAGRAM_BOB)

      stub_meta('1', instagram_comment('1', replies: [bobs], more_replies: 'MORE'))
      stub_meta('1/replies', { data: [], paging: meta_paging('MORE2') }, after: 'MORE')
      expect(look(stored_comment(instagram, '2'))).to be(false)
      stub_gone('1')
      expect(look(stored_comment(instagram, '2'))).to be(false)
      expect(states(instagram).values.uniq).to eq(['visible'])

      stub_meta('1', instagram_comment('1', replies: [bobs]))
      expect(look(stored_comment(instagram, '2'))).to be(true)
    end
  end

  it 'has what cannot be written for the loss of that publication alone, and says that something is missing' do
    stub_facebook_posts(facebook_post(comments: [facebook_comment("1001_#{'1' * 300}")]),
                        facebook_post('1002', comments: [facebook_comment('1002_1')]))

    log = everything_logged { refresh }

    expect(states.keys).to eq(['1002_1'])
    expect(page).to have_attributes(refreshed_at: be_present, refresh_problem: 'unavailable')
    expect(log).to include('comments under 100000000000001_1001 could not be kept. ActiveRecord::RecordInvalid')
  end

  it 'takes in the comments under a post with a text of any length' do
    stub_facebook_posts(facebook_post(comments: [question], message: 'Boots! ' * 9000))

    expect(refresh.refresh_problem).to be_nil
    expect(states.keys).to eq(['1001_1'])
    expect(page.posts.sole.caption).to start_with('Boots! Boots!')
  end

  it 'settles a reply that Meta never answered about' do
    take_comments(page, remote_comment('1001_1'))
    action = stored_comment(page, '1001_1').actions.create!(operation_id: 'one', kind: 'reply', text: '80 euros', state: 'unknown')
    own = facebook_comment('1001_2', by: MetaCommentStubs::STORE, text: '80 euros', at: 1.second.from_now, under: question)
    stub_facebook_posts(facebook_post(comments: [own, question]))

    refresh

    expect(action.reload).to have_attributes(state: 'done', external_id: '1001_2')
    expect(page.comments.waiting).to eq([])
  end

  describe 'one at a time' do
    let(:key) { "inclamo:meta:comments:#{page.id}" }

    after { Redis::Alfred.delete(key) }

    it 'leaves the source to whoever is at it' do
      Redis::Alfred.set(key, 'someone', nx: true, ex: 60)

      refresh

      expect(page.refreshed_at).to be_nil
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
      expect(Redis::Alfred.get(key)).to eq('someone')
    end

    it 'lets go of it afterwards, after a fault too' do
      stub_request(:get, /published_posts/).to_raise(NoMethodError)

      expect { refresh }.to raise_error(NoMethodError)

      expect(Redis::Alfred.get(key)).to be_nil
    end
  end

  it 'does not ask again within 20 seconds unless a person wants it to' do
    stub_facebook_posts
    refresh(force: false)
    refresh(force: false)
    expect(a_request(:get, /published_posts/)).to have_been_made.once

    refresh
    travel_to(21.seconds.from_now) { refresh(force: false) }
    expect(a_request(:get, /published_posts/)).to have_been_made.times(3)
  end

  it 'reads nothing for an account that is not offered comments, and survives the end of the setup' do
    offering_comments(accounts: '') { refresh }
    expect(page.refreshed_at).to be_nil

    stub_request(:get, /published_posts/).to_return do
      Inclamo::MetaCommentSource.delete_all
      { status: 200, body: { data: [facebook_post(comments: [question])] }.to_json }
    end
    expect { described_class.call(page, force: true) }.not_to raise_error
    expect(Inclamo::MetaComment.count).to eq(0)
  end
end
