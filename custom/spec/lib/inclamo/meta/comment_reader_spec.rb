# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# What Meta is asked, and what its answers are made into.
RSpec.describe Inclamo::Meta::CommentReader do
  let(:inbox) { create_page_inbox(create(:account), instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:page) { set_up_comments(inbox) }
  let(:instagram) { set_up_comments(inbox, network: 'instagram') }
  let(:at) { MetaCommentStubs::WRITTEN_AT }
  let(:store) { MetaCommentStubs::STORE }

  before { use_facebook_app }

  def reader(setup, seconds: 10)
    described_class.new(setup, deadline: Inclamo::Meta::Deadline.new(seconds))
  end

  def asked_of(path, **params)
    reads_of(path).with { |request| request.uri.query_values.symbolize_keys.slice(*params.keys) == params }
  end

  describe 'a Page' do
    let(:question) { facebook_comment('1001_1', attachment: 'photo') }

    it 'gives its newest posts with their comments in one call' do
      answer = facebook_comment('1001_2', by: store, text: 'Alice, 80 euros', at: at + 1.minute, under: question, hidden: true,
                                          tags: { '5001' => 'Alice' })
      stub_facebook_posts(facebook_post(comments: [answer, question]), facebook_post('1002'))

      first, second = reader(page).newest.to_a

      expect(first.first).to have_attributes(id: '100000000000001_1001', type: 'post', caption: 'Post 1001', published_at: Time.utc(2026, 11, 20, 10))
      expect(first.second.map(&:to_h)).to eq(
        [{ external_id: '1001_2', publication_id: '100000000000001_1001', parent_id: '1001_1', parent_author_id: '5001',
           author_id: MetaStubs::PAGE_ID, author_name: 'Example Boots', text: 'Alice, 80 euros', attachment_type: nil,
           permalink: 'https://www.facebook.com/example/posts/1?comment_id=2', written_at: at + 1.minute, hidden: true, named: ['5001'],
           tagged: [[0, 5]] },
         { external_id: '1001_1', publication_id: '100000000000001_1001', parent_id: nil, parent_author_id: nil, author_id: '5001',
           author_name: 'Alice', text: 'How much?', attachment_type: 'photo', permalink: 'https://www.facebook.com/example/posts/1?comment_id=1',
           written_at: at, hidden: false, named: [], tagged: [] }]
      )
      expect(first.third).to eq(described_class::ALWAYS)
      expect(second.first.id).to eq('100000000000001_1002')
      expect(second.second).to eq([])
      fields = 'id,message,created_time,permalink_url,full_picture,' \
               "comments.limit(25).filter(stream).order(reverse_chronological){#{described_class::FACEBOOK}}"
      expect(asked_of("#{MetaStubs::PAGE_ID}/published_posts", fields: fields, limit: '25')
        .with(headers: { 'Authorization' => "Bearer #{MetaStubs::PAGE_TOKEN}" })).to have_been_made.once
      expect(meta_calls).to have_been_made.once
    end

    it 'is read by two pages of its posts, and what came before a failure is not lost' do
      stub_meta("#{MetaStubs::PAGE_ID}/published_posts", { data: [facebook_post], paging: meta_paging('TWO') })
      stub_meta("#{MetaStubs::PAGE_ID}/published_posts", { data: [facebook_post('1002')], paging: meta_paging('THREE') }, after: 'TWO')
      expect(reader(page).newest.map { |publication,| publication.id.split('_').last }).to eq(%w[1001 1002])

      stub_meta_error("#{MetaStubs::PAGE_ID}/published_posts", 4, after: 'TWO')
      read = []
      expect { reader(page).newest { |publication,| read << publication.id } }.to raise_error(Inclamo::Meta::Error, /rate_limited/)
      expect(read).to eq(['100000000000001_1001'])
    end

    it 'has a post read further while comments may be missing between the oldest shown and the last whole reading' do
      newest = facebook_comment('1001_9', at: at + 9.minutes)
      older = facebook_comment('1001_8', at: at + 8.minutes)
      stub_facebook_posts(facebook_post(comments: [newest], more: 'OLDER'))
      stub_meta("#{MetaStubs::PAGE_ID}_1001/comments", { data: [older], paging: meta_paging(nil) }, after: 'OLDER')

      _, comments, since = reader(page).newest.first
      expect(comments.map(&:external_id)).to eq(%w[1001_9 1001_8])
      expect(since).to eq(described_class::ALWAYS)
      asked = { fields: described_class::FACEBOOK, filter: 'stream', order: 'reverse_chronological', limit: '50', after: 'OLDER' }
      expect(asked_of("#{MetaStubs::PAGE_ID}_1001/comments", **asked)).to have_been_made.once

      stub_meta("#{MetaStubs::PAGE_ID}_1001/comments", { data: [older], paging: meta_paging('OLDEST') }, after: 'OLDER')
      expect(reader(page).newest.first.third).to eq(at + 8.minutes)
    end

    it 'has it read no further than to what was written a minute before the last whole reading' do
      shown = facebook_comment('1001_9', at: at + 9.minutes)
      stub_facebook_posts(facebook_post(comments: [shown], more: 'OLDER'))
      stub_meta("#{MetaStubs::PAGE_ID}_1001/comments", { data: [], paging: meta_paging(nil) }, after: 'OLDER')

      # That it is stored says nothing of what was written before it.
      take_comments(page, remote_comment('1001_9', at: at + 9.minutes))
      expect(reader(page).newest.first.third).to eq(described_class::ALWAYS)
      page.posts.sole.update!(read_until: at + 10.minutes)
      expect(reader(page).newest.first.third).to eq(described_class::ALWAYS)

      page.posts.sole.update!(read_until: at + 10.minutes + 1.second)
      WebMock.reset_executed_requests!
      expect(reader(page).newest.first.third).to eq(at + 9.minutes)
      expect(meta_calls).to have_been_made.once
    end

    it 'has an empty list with a further page for what it is: nobody knows what is missing' do
      stub_facebook_posts(facebook_post.merge(comments: { data: [], paging: meta_paging('OLDER') }))

      expect(reader(page).newest.first.third).to be_nil
    end

    it 'says how many comments Meta counts, whether or not it shows them' do
      stub_meta('100000000000001_1001', { comments: { data: [], summary: { total_count: 3 } } })
      stub_meta(MetaCommentStubs::MEDIA, { id: MetaCommentStubs::MEDIA, comments_count: 2 })
      expect(reader(page).counted('100000000000001_1001')).to eq(3)
      expect(reader(instagram).counted(MetaCommentStubs::MEDIA)).to eq(2)
      expect(asked_of('100000000000001_1001', fields: 'comments.filter(stream).limit(1).summary(true)')).to have_been_made.once
      expect(asked_of(MetaCommentStubs::MEDIA, fields: 'comments_count')).to have_been_made.once

      stub_meta('100000000000001_1001', { id: '100000000000001_1001' })
      expect(reader(page).counted('100000000000001_1001')).to be_nil
      stub_meta_error('100000000000001_1001', 100)
      expect(reader(page).counted('100000000000001_1001')).to be_nil
      stub_gone('100000000000001_1001')
      expect(reader(page).counted('100000000000001_1001')).to eq(0)
    end

    it 'does not go back behind the beginning of the setup' do
      stub_facebook_posts(facebook_post(comments: [facebook_comment('1001_1', at: page.activated_at - 1.minute)], more: 'OLDER'))

      reader(page).newest.to_a

      expect(meta_calls).to have_been_made.once
    end

    it 'gives one post and one comment by their ids' do
      stub_meta('100000000000001_1001', facebook_post(comments: [question]))
      stub_meta('1001_1', question)

      publication, comments, = reader(page).of_post('100000000000001_1001')
      expect([publication.id, comments.map(&:external_id)]).to eq(['100000000000001_1001', ['1001_1']])
      expect(reader(page).publication('100000000000001_1001').caption).to eq('Post 1001')
      expect(reader(page).one('1001_1')).to eq(comments.first)
    end

    it 'has a comment that is deleted for nothing, and any other failure for what it is' do
      stub_gone('1001_1')
      expect(reader(page).one('1001_1')).to be_nil

      stub_meta_error('1001_1', 190)
      expect { reader(page).one('1001_1') }.to raise_error(Inclamo::Meta::Error, /reconnect/)
      stub_meta('1001_1', { id: '1001_1' })
      expect { reader(page).one('1001_1') }.to raise_error(Inclamo::Meta::Error, /unavailable/)
      expect { reader(page, seconds: 0).one('1001_1') }.to raise_error(Inclamo::Meta::Error, /unavailable/)
    end

    it 'leaves out what has no date, and an author Meta does not name' do
      unnamed = facebook_comment('1001_2', by: nil, under: facebook_comment('1001_3', by: nil))
      stub_facebook_posts(facebook_post(comments: [question.except(:created_time), unnamed]), facebook_post('1002').except(:created_time))

      (_, comments), *others = reader(page).newest.to_a

      expect(others).to eq([])
      expect(comments.sole).to have_attributes(external_id: '1001_2', author_id: nil, author_name: nil, parent_id: '1001_3', parent_author_id: nil,
                                               author_key: 'comment:1001_2')
    end

    it 'names the posts of its Reels' do
      stub_facebook_posts(reels: meta_fixture('page_reels')['data'])

      expect(reader(page).reels.map(&:id)).to all(start_with("#{MetaStubs::PAGE_ID}_"))
      expect(reader(instagram).reels).to eq([])
    end
  end

  describe 'an Instagram account' do
    let(:question) { instagram_comment('1', replies: [answer]) }
    let(:answer) { instagram_comment('2', by: MetaCommentStubs::INSTAGRAM_STORE, text: '@alice.a @Bob_B. yes @carol', at: at + 1.minute) }

    it 'gives its newest media with their comments and the replies under them in one call' do
      stub_instagram_media(instagram_media(comments: [question]), instagram_media('17900000000000002', media_product_type: 'STORY'))

      publication, comments, since = reader(instagram).newest.to_a.sole

      expect(publication).to have_attributes(id: MetaCommentStubs::MEDIA, account_name: 'example.boots')
      expect(comments.map(&:to_h)).to eq(
        [{ external_id: '1', publication_id: MetaCommentStubs::MEDIA, parent_id: nil, parent_author_id: nil, author_id: '6001',
           author_name: 'alice.a', text: 'How much?', attachment_type: nil, permalink: nil, written_at: at, hidden: false, named: [],
           tagged: [] },
         { external_id: '2', publication_id: MetaCommentStubs::MEDIA, parent_id: '1', parent_author_id: '6001', author_id: MetaStubs::INSTAGRAM_ID,
           author_name: 'example.boots', text: '@alice.a @Bob_B. yes @carol', attachment_type: nil, permalink: nil, written_at: at + 1.minute,
           hidden: false, named: %w[alice.a bob_b], tagged: [] }]
      )
      expect(since).to eq(described_class::ALWAYS)
      own = described_class::INSTAGRAM
      fields = 'id,caption,media_type,media_product_type,media_url,thumbnail_url,permalink,timestamp,username,' \
               "comments.limit(25){#{own},replies.limit(25){#{own}}}"
      expect(asked_of("#{MetaStubs::INSTAGRAM_ID}/media", fields: fields, limit: '25')).to have_been_made.once
      expect(meta_calls).to have_been_made.once
    end

    it 'is read further by one page of comments and of the replies under one' do
      stub_instagram_media(instagram_media(comments: [instagram_comment('1', replies: [answer], more_replies: 'REPLIES')], more: 'OLDER'))
      stub_meta("#{MetaCommentStubs::MEDIA}/comments", { data: [instagram_comment('4')], paging: meta_paging(nil) }, after: 'OLDER')
      stub_meta('1/replies', { data: [instagram_comment('3', under: '1')], paging: meta_paging(nil) }, after: 'REPLIES')

      _, comments, since, cut_off = reader(instagram).newest.first
      expect(comments.map { |one| [one.external_id, one.parent_author_id] }).to eq([['1', nil], %w[2 6001], %w[3 6001], ['4', nil]])
      expect([since, cut_off]).to eq([described_class::ALWAYS, []])

      # More replies under one say nothing of the comments beside it, and the other way round.
      stub_meta('1/replies', { data: [], paging: meta_paging('MORE') }, after: 'REPLIES')
      expect(reader(instagram).newest.first.last(2)).to eq([described_class::ALWAYS, ['1']])
      oldest = instagram_comment('4', at: at - 1.hour)
      stub_meta("#{MetaCommentStubs::MEDIA}/comments", { data: [oldest], paging: meta_paging('OLDEST') }, after: 'OLDER')
      expect(reader(instagram).newest.first.last(2)).to eq([at - 1.hour, ['1']])
    end

    it 'gives one comment with the replies under it' do
      stub_meta('1', instagram_comment('1', replies: [answer], more_replies: 'REPLIES'))
      stub_meta('1/replies', { data: [instagram_comment('3', under: '1')], paging: meta_paging(nil) }, after: 'REPLIES')

      comments, whole = reader(instagram).discussion('1', MetaCommentStubs::MEDIA)
      expect(comments.map { |one| [one.external_id, one.publication_id, one.parent_author_id] })
        .to eq([['1', MetaCommentStubs::MEDIA, nil], ['2', MetaCommentStubs::MEDIA, '6001'], ['3', MetaCommentStubs::MEDIA, '6001']])
      expect(whole).to be(true)
      own = described_class::INSTAGRAM
      expect(asked_of('1', fields: "#{own},replies.limit(25){#{own}}")).to have_been_made.once

      stub_meta('1/replies', { data: [], paging: meta_paging('MORE') }, after: 'REPLIES')
      expect(reader(instagram).discussion('1', MetaCommentStubs::MEDIA).last).to be(false)
      stub_gone('1')
      expect(reader(instagram).discussion('1', MetaCommentStubs::MEDIA)).to be_nil
    end

    it 'gives one comment with its publication and with who wrote the one above it' do
      stub_meta('2', instagram_comment('2', by: MetaCommentStubs::INSTAGRAM_BOB, under: '1').merge(media: { id: MetaCommentStubs::MEDIA }))
      stub_meta('1', instagram_comment('1'))
      expect(reader(instagram).one('2')).to have_attributes(publication_id: MetaCommentStubs::MEDIA, parent_id: '1', parent_author_id: '6001')

      stub_gone('1')
      expect(reader(instagram).one('2')).to have_attributes(parent_id: '1', parent_author_id: nil)
    end
  end

  it 'says whether the inbox may receive the comments now' do
    stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['instagram_manage_comments'])

    expect(reader(page).access).to have_attributes(status: 'ok', receive: true)
    expect(reader(instagram).access).to have_attributes(status: 'permission', receive: false)
  end
end
