# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe Inclamo::Meta::Gallery do
  let(:account) { create(:account) }
  let(:newest) { Time.utc(2026, 12, 20, 12) }
  let(:posts) { "#{MetaStubs::PAGE_ID}/published_posts" }
  let(:reels) { "#{MetaStubs::PAGE_ID}/video_reels" }
  let(:media) { "#{MetaStubs::INSTAGRAM_ID}/media" }

  def sources
    account.inboxes.order(:id).flat_map { |inbox| Inclamo::Meta::Source.of(inbox) }
  end

  def answer(cursor: nil, chosen: sources, **options)
    progress = cursor ? Inclamo::Meta::Cursor.load(cursor) : {}
    described_class.new(account_id: account.id, sources: sources, chosen: chosen, **progress, **options).call
  end

  def ids(given)
    given[:publications].pluck(:id)
  end

  def status_of(given, id)
    given[:sources].find { |source| source[:id] == id }.slice(:status, :missing)
  end

  def calls_to(path)
    a_request(:get, /#{path}/)
  end

  # Every answer from the first to the last.
  def answers(limit: 20, **options)
    all = [answer(**options)]
    while all.last[:page][:has_more]
      raise 'the gallery does not end' if all.size == limit

      all << answer(cursor: all.last[:page][:cursor], **options)
    end
    all
  end

  describe 'the order' do
    before { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }

    it 'shows posts, Reels and Instagram media as one list, newest first, reading on while Meta has more' do
      stub_example_page
      stub_example_instagram

      given = answer

      expect(ids(given)).to eq(%w[100000000000001_1001 17900000000000001 100000000000001_2001 100000000000001_1002 9002 100000000000001_1003
                                  17900000000000004 17900000000000005 100000000000001_1004 100000000000001_1005 100000000000001_1006])
      expect(given[:page]).to eq(has_more: false, cursor: nil, searched_to: nil)
      expect(given[:sources].pluck(:status)).to eq(%w[ok ok])
      expect(meta_calls).to have_been_made.times(4)
    end

    it 'shows a Reel that is among the posts too once, by its own record, with the picture of its post and the date it came out' do
      stub_example_page
      stub_example_instagram

      reel = answer[:publications].find { |one| one[:id] == '100000000000001_1006' }

      expect(reel).to include(type: 'reel', caption: 'How we make a sole, step by step', published_at: '2026-12-01T10:00:00Z',
                              preview_url: 'https://scontent.example.com/sole-post.jpg')
    end

    it 'shows such a Reel once also when its own record is the newer of the two' do
      reel = { id: '9100', post_id: '1', description: 'As a Reel', picture: 'https://scontent.example.com/small.jpg', created_time: (newest + 1.minute).iso8601, permalink_url: '/reel/9100/' }
      stub_meta(posts, meta_posts([1, 2], newest: newest))
      stub_meta(reels, { data: [reel] })
      stub_meta(media)

      expect(answer[:publications].pluck(:id, :caption, :preview_url))
        .to eq([['100000000000001_1', 'As a Reel', 'https://scontent.example.com/small.jpg'], ['100000000000001_2', 'Post 2', nil]])
    end

    it 'names a Reel whose post id Meta has not given by its post, when that is listed' do
      nameless = { id: '9100', description: 'As a Reel', created_time: newest.iso8601, permalink_url: '/reel/9100/' }
      stub_meta(reels, { data: [nameless] })
      stub_meta(media)

      [newest - 1.minute, newest, newest + 1.minute].each do |time|
        post = meta_posts([1], newest: time)
        post[:data].first[:permalink_url] = 'https://www.facebook.com/reel/9100/'
        stub_meta(posts, post)

        expect(answer(fresh: true)[:publications]).to contain_exactly(a_hash_including(id: '100000000000001_1', caption: 'As a Reel', bindable: true))
      end
    end

    it 'gives a Reel without a post id no ref' do
      stub_example_page
      stub_example_instagram

      expect(answer[:publications].find { |one| one[:id] == '9002' }).to include(bindable: false, ref: nil, type: 'reel')
    end

    it 'reads on past a short and an empty page' do
      stub_meta(posts, { data: [], paging: meta_paging('P2') })
      stub_meta(posts, meta_posts([1], newest: newest, after: 'P3'), after: 'P2')
      stub_meta(posts, { data: [], paging: meta_paging('P4') }, after: 'P3')
      stub_meta(posts, meta_posts([2], newest: newest - 1.day), after: 'P4')
      stub_meta(reels)
      stub_meta(media)

      expect(ids(answer)).to eq(%w[100000000000001_1 100000000000001_2])
    end
  end

  describe 'further answers' do
    before { create_page_inbox(account) }

    it 'go on where the last one stopped, without a gap or a repetition' do
      stub_meta(posts, meta_posts(1..50, newest: newest, after: 'P2'))
      stub_meta(posts, meta_posts(51..60, newest: newest - 50.hours), after: 'P2')
      stub_meta(reels, { data: (1..30).map { |id| { id: "9#{id}", post_id: "7#{id}", created_time: (newest - (id * 90).minutes).iso8601 } } })

      all = answers

      expect(all.map { |one| one[:publications].size }).to eq([24, 24, 24, 18])
      shown = all.flat_map { |one| one[:publications] }
      expect(shown.pluck(:id).uniq.size).to eq(90)
      expect(shown.pluck(:published_at)).to eq(shown.pluck(:published_at).sort.reverse)
      # Each page is asked for once within a minute.
      expect(meta_calls).to have_been_made.times(3)
    end

    it 'keep their place when a post was published or deleted meanwhile' do
      stub_meta(reels)
      stub_meta(posts, meta_posts(1..40, newest: newest))
      first = answer
      later = meta_posts(1..40, newest: newest)
      # The last one shown is gone, and a new one is first.
      later[:data].delete_at(23)
      later[:data].unshift(meta_posts([99], newest: newest + 1.hour)[:data].first)
      stub_meta(posts, later)

      second = answer(cursor: first[:page][:cursor], fresh: true)

      expect(ids(second)).to eq((25..40).map { |id| "100000000000001_#{id}" })
    end

    it 'keep a listing that failed for a moment and end one that needs a person' do
      stub_meta(posts, meta_posts([1], newest: newest))
      stub_meta_error(reels, 80_001)

      first = answer
      expect(ids(first)).to eq(['100000000000001_1'])
      expect(status_of(first, 'facebook:100000000000001')).to eq(status: 'ok', missing: ['reels'])
      expect(first[:page]).to include(has_more: true, searched_to: nil)

      stub_meta(reels, meta_fixture('page_reels'))
      travel_to(61.seconds.from_now) do
        expect(ids(answer(cursor: first[:page][:cursor]))).to eq(%w[100000000000001_2001 9002 100000000000001_1006])
      end

      stub_meta_error(reels, 10)
      expect(answer(fresh: true)[:page]).to eq(has_more: false, cursor: nil, searched_to: nil)
    end

    it 'end a listing whose next page Meta takes for an invalid parameter: its cursor would never work again' do
      stub_meta(posts, meta_posts(1..3, newest: newest, after: 'P1'))
      stub_meta_error(posts, 100, after: 'P1')
      stub_meta(reels)

      given = answer

      expect(ids(given).size).to eq(3)
      expect(status_of(given, 'facebook:100000000000001')).to eq(status: 'unavailable', missing: [])
      expect(given[:page]).to eq(has_more: false, cursor: nil, searched_to: nil)
    end

    it 'end at a page that names itself as the next one' do
      stub_meta(posts, meta_posts([1], newest: newest, after: 'P1'))
      stub_meta(posts, { data: [], paging: meta_paging('P1') }, after: 'P1')
      stub_meta(reels)

      given = Timeout.timeout(10) { answer }

      expect(ids(given)).to eq(['100000000000001_1'])
      expect(given[:page]).to eq(has_more: false, cursor: nil, searched_to: nil)
      expect(meta_calls).to have_been_made.times(3)
    end

    it 'ignore listings of sources that are not among the chosen ones' do
      stub_meta(posts, meta_posts(1..30, newest: newest))
      stub_meta(reels)
      other = create_page_inbox(account, page_id: '100000000000002')
      stub_meta('100000000000002/published_posts')
      stub_meta('100000000000002/video_reels')
      cursor = answer[:page][:cursor]

      given = answer(cursor: cursor, chosen: Inclamo::Meta::Source.of(other))

      expect(given[:publications]).to eq([])
      expect(given[:page][:has_more]).to be(false)
    end
  end

  # A listing that ended is not read by the answers after it: they have
  # nothing to say of it, and what the first one said stays true.
  describe 'how a Page was read, over several answers' do
    let(:page) { 'facebook:100000000000001' }
    let(:thirty_reels) { { data: (1..30).map { |id| { id: "9#{id}", post_id: "7#{id}", created_time: (newest - id.hours).iso8601 } } } }

    before { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }

    def two_answers
      chosen = sources.first(1)
      first = answer(chosen: chosen)
      expect(first[:page][:has_more]).to be(true)
      [first, answer(cursor: first[:page][:cursor], chosen: chosen)]
    end

    it 'is said once of posts refused for good, while the Reels go on' do
      stub_meta_error(posts, 10)
      stub_meta(reels, thirty_reels)

      first, second = two_answers

      expect(ids(second).size).to eq(6)
      expect(status_of(first, page)).to eq(status: 'permission', missing: [])
      expect(status_of(second, page)).to eq(status: nil, missing: [])
    end

    it 'is said once of Reels refused for good, while the posts go on' do
      stub_meta(posts, meta_posts(1..30, newest: newest))
      stub_meta_error(reels, 10)

      first, second = two_answers

      expect(ids(second).size).to eq(6)
      expect(status_of(first, page)).to eq(status: 'ok', missing: ['reels'])
      expect(status_of(second, page)).to eq(status: 'ok', missing: nil)
    end

    it 'is said anew of Reels that failed for a moment and were read after it' do
      stub_meta(posts, meta_posts(1..3, newest: newest))
      stub_meta_error(reels, 1)
      first = answer(chosen: sources.first(1))
      stub_meta(reels, meta_fixture('page_reels'))

      second = travel_to(16.seconds.from_now) { answer(cursor: first[:page][:cursor], chosen: sources.first(1)) }

      expect(status_of(first, page)).to eq(status: 'ok', missing: ['reels'])
      expect(status_of(second, page)).to eq(status: nil, missing: [])
    end

    it 'names Reels refused for good also while the posts failed for a moment: no later answer would' do
      stub_meta_error(posts, 1)
      stub_meta_error(reels, 10)
      first = answer(chosen: sources.first(1))
      stub_meta(posts, meta_posts(1..3, newest: newest))

      second = travel_to(16.seconds.from_now) { answer(cursor: first[:page][:cursor], chosen: sources.first(1)) }

      expect(status_of(first, page)).to eq(status: 'unavailable', missing: ['reels'])
      expect(status_of(second, page)).to eq(status: 'ok', missing: nil)
    end

    it 'names the Reels when they alone were asked for again, and failed again' do
      stub_meta(posts, meta_posts(1..3, newest: newest))
      stub_meta_error(reels, 1)

      expect(status_of(two_answers.last, page)).to eq(status: nil, missing: ['reels'])
    end

    it 'is not said of a source this answer did not ask' do
      stub_example_page
      stub_example_instagram

      expect(status_of(answer(chosen: sources.first(1)), 'instagram:17840000000000001')).to eq(status: nil, missing: nil)
      expect(status_of(answer(chosen: sources.last(1)), page)).to eq(status: nil, missing: nil)
      expect(status_of(answer(chosen: sources.last(1)), 'instagram:17840000000000001')).to eq(status: 'ok', missing: [])
    end
  end

  describe 'a source that cannot be read' do
    before do
      create_page_inbox(account)
      create_page_inbox(account, page_id: '100000000000002', token: 'other-token-for-specs')
      stub_example_page
      stub_meta('100000000000002/video_reels')
    end

    { 190 => 'reconnect', 10 => 'permission', 80_001 => 'rate_limited', 1 => 'unavailable' }.each do |code, status|
      it "is #{status} after Meta's #{code}, and the others stay readable" do
        stub_meta_error('100000000000002/published_posts', code)

        given = answer

        expect(status_of(given, 'facebook:100000000000002')).to eq(status: status, missing: [])
        expect(status_of(given, 'facebook:100000000000001')).to eq(status: 'ok', missing: [])
        expect(given[:publications].size).to eq(8)
      end
    end

    it 'leaves the connection as it is: no mail, no mark, no job' do
      stub_meta_error('100000000000002/published_posts', 190)
      channel = Channel::FacebookPage.find_by!(page_id: '100000000000002')

      expect { 3.times { answer(fresh: true) } }.not_to have_enqueued_job
      expect(channel.authorization_error_count).to eq(0)
      expect(channel).not_to be_reauthorization_required
    end
  end

  describe 'the limit of calls' do
    before do
      create_page_inbox(account)
      stub_meta(reels)
    end

    it 'answers what was found so far, says down to which time, and goes on from there' do
      stub_meta(posts, meta_posts([1], newest: newest, after: 'P1'))
      (1..13).each { |page| stub_meta(posts, { data: [], paging: meta_paging("P#{page + 1}") }, after: "P#{page}") }
      stub_meta(posts, meta_posts([2], newest: newest - 1.year), after: 'P14')

      first = answer

      expect(meta_calls).to have_been_made.times(12)
      expect(ids(first)).to eq(['100000000000001_1'])
      expect(first[:page]).to include(has_more: true, searched_to: '2026-12-20T12:00:00Z')
      expect(ids(answer(cursor: first[:page][:cursor]))).to eq(['100000000000001_2'])
    end

    it 'does not begin a call when the time is up' do
      stub_meta(posts, meta_posts([1], newest: newest, after: 'P1'))
      stub_meta(posts, meta_posts([2], newest: newest - 1.day), after: 'P1')
      stub_const('Inclamo::Meta::PageReader::LEAST_TIME', 11)

      expect(answer[:page]).to include(has_more: true, searched_to: '2026-12-20T12:00:00Z')
      expect(meta_calls).to have_been_made.times(2)
    end

    it 'comes to every one of many sources in turn' do
      (2..8).each do |page|
        create_page_inbox(account, page_id: "10#{page}")
        stub_meta("10#{page}/published_posts", meta_posts([1], newest: newest - page.days, page_id: "10#{page}"))
        stub_meta("10#{page}/video_reels")
      end
      stub_meta(posts, meta_posts([1], newest: newest))

      first, second = answers

      expect(first[:sources].pluck(:status)).to eq((['ok'] * 6) + [nil, nil])
      expect(first[:page][:searched_to]).to eq('2026-12-14T12:00:00Z')
      expect(second[:sources].last(2).pluck(:status)).to eq(%w[ok ok])
      expect(ids(first) + ids(second)).to eq(['100000000000001_1'] + (2..8).map { |page| "10#{page}_1" })
    end

    it 'asks first for the sources the last answer did not come to' do
      (2..7).each do |page|
        create_page_inbox(account, page_id: "10#{page}")
        stub_meta("10#{page}/published_posts", meta_posts([1], newest: newest - page.days, page_id: "10#{page}"))
        # A Reel far in the past keeps this listing in the cursor as well.
        stub_meta("10#{page}/video_reels", { data: [{ id: '5', post_id: '5', created_time: 1_000_000_000 }] })
      end
      stub_meta(posts, meta_posts(1..30, newest: newest))
      stub_meta(reels, { data: [{ id: '5', post_id: '5', created_time: 1_000_000_000 }] })

      first = answer(fresh: true)
      second = answer(cursor: first[:page][:cursor], fresh: true)

      expect(first[:sources].pluck(:status)).to eq((['ok'] * 6) + [nil])
      expect(second[:sources].last[:status]).to eq('ok')
    end

    it 'reads the first pages at the same time' do
      together = Concurrent::CountDownLatch.new(2)
      [posts, reels].each do |path|
        stub_request(:get, /#{path}/).to_return do
          together.count_down
          { status: together.wait(5) ? 200 : 500, body: { data: [] }.to_json }
        end
      end

      expect(answer[:sources].first).to include(status: 'ok', missing: [])
    end
  end

  describe 'the filters' do
    before do
      create_page_inbox(account)
      stub_example_page
      create(:inclamo_shopify_connection, account: account)
      stub_shopify_fixture(:products_by_ids, 'products_by_ids')
      bind_publication(account, '100000000000001_1001', product_gid: 'gid://shopify/Product/501')
      bind_publication(account, '100000000000001_2001', url: 'https://shop.example.com/laces')
      bind_publication(account, '100000000000001_1005')
    end

    it 'tells product, link and nothing apart; a cleared choice is nothing' do
      expect(ids(answer(kind: 'product'))).to eq(['100000000000001_1001'])
      expect(ids(answer(kind: 'link'))).to eq(['100000000000001_2001'])
      expect(ids(answer(kind: 'unbound'))).to eq(%w[100000000000001_1002 9002 100000000000001_1003 100000000000001_1004
                                                    100000000000001_1005 100000000000001_1006])
    end

    it 'leaves a second post with the same text and picture unbound' do
      same = answer(query: 'winter boots are back')[:publications]

      expect(same.pluck(:id)).to eq(%w[100000000000001_1001 100000000000001_1003])
      expect(same.map { |one| one[:binding][:revision] }).to eq([1, 0])
      expect(same.last[:binding]).to eq(revision: 0, product: nil, url: nil, updated_at: nil, updated_by: nil)
    end

    it 'stops as soon as everything bound was found' do
      given = answer(kind: 'product')

      expect(given[:page]).to eq(has_more: false, cursor: nil, searched_to: nil)
      # The first pages only: the second page of posts is not asked for.
      expect(meta_calls).to have_been_made.times(2)
    end

    it 'stops so also when it was found over several answers, on pages long left' do
      stub_meta(posts, meta_posts(1..20, newest: newest, after: 'P2'))
      stub_meta(posts, meta_posts(21..40, newest: newest - 20.hours, after: 'P3'), after: 'P2')
      stub_meta(posts, meta_posts(41..45, newest: newest - 40.hours), after: 'P3')
      stub_meta(reels)
      Inclamo::MetaPostBinding.delete_all
      (1..30).each { |id| bind_publication(account, "100000000000001_#{id}", url: "https://shop.example.com/#{id}") }

      first = answer(kind: 'link')
      second = answer(kind: 'link', cursor: first[:page][:cursor])

      expect([first, second].map { |given| ids(given).size }).to eq([24, 6])
      expect(second[:page]).to eq(has_more: false, cursor: nil, searched_to: nil)
      expect(meta_calls.with { |request| request.uri.query_values['after'] == 'P3' }).not_to have_been_made

      # More of them than a cursor holds: the listing is read to its end.
      stub_const('Inclamo::Meta::Cursor::MAX_PASSED', 29)
      expect(answers(kind: 'link').flat_map { |given| ids(given) }).to eq((1..30).map { |id| "100000000000001_#{id}" })
      expect(meta_calls.with { |request| request.uri.query_values['after'] == 'P3' }).to have_been_made.once
    end

    it 'takes from a cursor only the bindings of the chosen sources, and only for a filter that ends by them' do
      theirs = bind_publication(create(:account), '100000000000001_2001', url: 'https://shop.example.com/')
      elsewhere = bind_publication(account, '1_1', source_id: '1', url: 'https://shop.example.com/')
      mine = Inclamo::MetaPostBinding.find_by!(account: account, publication_id: '100000000000001_2001')
      start = { 'facebook:100000000000001/posts' => [nil, nil], 'facebook:100000000000001/reels' => [nil, nil] }

      others = Inclamo::Meta::Cursor.dump(start, [theirs.id, elsewhere.id, 0, -1, 10**30])
      expect(ids(answer(kind: 'link', cursor: others))).to eq(['100000000000001_2001'])
      expect(ids(answer(cursor: Inclamo::Meta::Cursor.dump(start, [mine.id])))).to include('100000000000001_2001')
      expect(ids(answer(kind: 'link', cursor: Inclamo::Meta::Cursor.dump(start, [mine.id])))).to eq([])
    end

    it 'does not ask Meta for what nobody bound' do
      Inclamo::MetaPostBinding.where.not(url: nil).delete_all

      given = answer(kind: 'link')

      expect(given).to include(publications: [], page: { has_more: false, cursor: nil, searched_to: nil })
      expect(given[:sources].pluck(:status)).to eq([nil])
      expect(meta_calls).not_to have_been_made
    end

    it 'finds by the text, the bound link and the title of the bound product, whatever the case' do
      expect(ids(answer(query: '  LACING in '))).to eq(['100000000000001_2001'])
      expect(ids(answer(query: 'example.com/LACES'))).to eq(['100000000000001_2001'])
      expect(ids(answer(query: 'Winter boot', kind: 'product'))).to eq(['100000000000001_1001'])
      expect(ids(answer(query: 'nothing like it'))).to eq([])
    end

    it 'finds a link in another alphabet as the card shows it, as it was pasted and as it is stored' do
      { '1002' => 'https://магазин.укр/чоботи', '1003' => 'https://shop.example.com/лампа', '1004' => 'https://shop.example.com/%FF' }.each do |id, link|
        bind_publication(account, "100000000000001_#{id}", url: Inclamo::Meta::WebLink.normalize(link))
      end

      ['чоботи', 'https://магазин.укр/чоботи', 'Магазин.укр', 'xn--80aairftm', 'xn--80aairftm.xn--j1amh/чоботи'].each do |query|
        expect(ids(answer(query: query))).to eq(['100000000000001_1002']), "did not find it by #{query}"
      end
      ['ЛАМПА', 'shop.example.com/лампа', 'https://shop.example.com/лампа', '/%D0%BB%D0%B0'].each do |query|
        expect(ids(answer(query: query))).to eq(['100000000000001_1003']), "did not find it by #{query}"
      end
    end

    it 'finds by the title of a product alone' do
      bind_publication(account, '100000000000001_1004', product_gid: 'gid://shopify/Product/502')

      expect(ids(answer(query: 'sandal'))).to eq(['100000000000001_1004'])
    end

    it 'shows bound products as the store has them, asking for all of them at once' do
      bind_publication(account, '100000000000001_1002', product_gid: 'gid://shopify/Product/504')

      products = answer[:publications].filter_map { |one| one[:binding][:product] }

      expect(products).to eq([
                               { id: 'gid://shopify/Product/501', title: 'Winter boot', state: 'active',
                                 image_url: 'https://cdn.shopify.com/s/files/1/0001/files/winter-boot.jpg',
                                 online_store_url: 'https://shop.example.com/products/winter-boot' },
                               { id: 'gid://shopify/Product/504', title: nil, state: 'missing', image_url: nil, online_store_url: nil }
                             ])
      expect(a_request(:post, shopify_graphql_url)).to have_been_made.once
    end

    it 'shows the gallery without a store that does not answer' do
      stub_request(:post, shopify_graphql_url).to_timeout

      given = answer

      expect(given[:publications].size).to eq(8)
      expect(given[:publications].first[:binding][:product]).to include(id: 'gid://shopify/Product/501', title: nil, state: 'unknown')
      expect(given[:catalogue]).to eq(available: true, error: nil, missing_scopes: [])
    end
  end

  describe 'what is remembered' do
    before { create_page_inbox(account) }

    it 'is asked of Meta again after a minute, when asked to, and with another token' do
      stub_example_page
      allow(Redis::Alfred).to receive(:setex).and_call_original
      2.times { answer }
      expect(meta_calls).to have_been_made.times(3)
      expect(Redis::Alfred).to have_received(:setex).with(a_string_starting_with('inclamo:meta:page:'), anything, 60).exactly(3).times

      answer(fresh: true)
      expect(meta_calls).to have_been_made.times(6)

      Channel::FacebookPage.find_by!(account: account).update!(page_access_token: 'renewed-token-for-specs')
      answer
      expect(meta_calls).to have_been_made.times(9)
    end

    { 80_001 => ['rate_limited', 60], 1 => ['unavailable', 15] }.each do |code, (status, seconds)|
      it "includes for #{seconds} seconds that a listing was #{status}, so that nobody's opening asks Meta again" do
        stub_meta_error(posts, code)
        stub_meta(reels)

        3.times { expect(status_of(answer, 'facebook:100000000000001')).to eq(status: status, missing: []) }
        travel_to((seconds - 2).seconds.from_now) { answer }
        expect(calls_to(posts)).to have_been_made.once

        travel_to((seconds + 1).seconds.from_now) { answer }
        expect(calls_to(posts)).to have_been_made.twice
      end
    end

    it 'does not include a refusal that someone has to act on' do
      stub_meta_error(posts, 190)
      stub_meta(reels)
      answer
      stub_example_page

      expect(ids(answer)).to include('100000000000001_1001')
    end

    it 'loses a failure with the first page that is read again' do
      stub_meta_error(posts, 80_001)
      stub_meta(reels)
      answer
      stub_meta(posts, meta_posts(1..24, newest: newest, after: 'P2'))
      stub_meta(posts, meta_posts([25], newest: newest - 1.month), after: 'P2')

      expect(ids(answer)).to eq([])
      again = answer(fresh: true)
      expect(ids(again).size).to eq(24)
      expect(ids(answer(cursor: again[:page][:cursor]))).to eq(['100000000000001_25'])
    end

    it 'includes that Meta did not answer, unless the call had too little time for it' do
      stub_request(:get, /#{posts}/).to_timeout
      stub_meta(reels)

      stub_const('Inclamo::Meta::PageReader::TIME_LIMIT', 4)
      2.times { answer }
      expect(calls_to(posts)).to have_been_made.twice

      stub_const('Inclamo::Meta::PageReader::TIME_LIMIT', 10)
      2.times { answer }
      expect(calls_to(posts)).to have_been_made.times(3)
    end
  end
end
