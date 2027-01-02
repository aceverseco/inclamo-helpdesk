# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_public')

# How the public lists are read beside the chats: by the same dispatcher and the
# same job, and only where the operator has switched them on.
RSpec.describe Inclamo::Marketplaces::PublicReading do
  include_context 'with public texts on Rozetka'

  let(:questions) { shop.feeds.find_by!(key: 'questions') }

  def dispatch
    jobs = []
    allow(Inclamo::Marketplaces::PollJob).to receive(:perform_later) { |*job| jobs << job }
    allow(Inclamo::Marketplaces::PollJob).to receive(:set).and_return(Inclamo::Marketplaces::PollJob)
    Inclamo::Marketplaces::Dispatch.call
    jobs.each { |job| Inclamo::Marketplaces::Poll.call(*job) }
  end

  # The pages that were asked for since the last time, of one list.
  def pages(list = :reviews)
    public_searches.select { |name, _| name == list }.map { |_, asked| asked['page'].to_i }.tap { public_searches.clear }
  end

  def many_reviews(count, from: now)
    count.times { |n| market_reviews << market_review(n + 1, "Review #{n + 1}", from - n.minutes) }
  end

  it 'brings in the last thirty days, and nothing older' do
    item_comments.push(item_comment(1, 'Of last week', now - 7.days), item_comment(2, 'Of two months ago', now - 60.days))
    market_reviews.push(market_review(1, 'Lately', now - 29.days), market_review(2, 'Long ago', now - 32.days))

    reading

    expect(shop.threads.public_entries.pluck(:external_id)).to contain_exactly('item-comment:1', 'market-review:1')
    expect(shop.reload).to have_attributes(problem: nil, last_success_at: now)
  end

  it 'goes on reading what it has shown for sixty days, and lets the end of the list move along' do
    shop.update!(started_at: now - 100.days)
    market_reviews.push(market_review(1, 'Within', now - 89.days), market_review(2, 'Without', now - 91.days))

    reading

    expect(shop.threads.public_entries.pluck(:external_id)).to eq(['market-review:1'])
  end

  it 'reads the first page each time, and the others in turn' do
    many_reviews(150)
    reading
    expect(pages).to eq([1, 2, 3, 4, 5])

    travel(15.minutes)
    reading
    expect(pages).to eq([1, 6, 7, 8, 2])

    travel(15.minutes)
    reading
    expect(pages).to eq([1, 3, 4, 5, 6])
    expect(shop.threads.public_entries.count).to eq(150)
  end

  it 'reads each of a few pages once, and brings in all twenty-one' do
    many_reviews(21)

    reading

    expect(pages).to eq([1, 2])
    expect(shop.threads.public_entries.count).to eq(21)
  end

  it 'finds an answer from the cabinet far down the list a little later' do
    many_reviews(150)
    reading
    market_reviews[120][:reply] = review_reply(5, 121, 'Thank you', now)
    travel(15.minutes)
    reading

    expect(texts_of('market-review:121').last).to eq(['shop', 'Thank you', 'published'])
  end

  it 'has the chats of a shop here before it asks for anything public, and says nothing of them when the key may not read reviews' do
    rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Where is my lamp?', now)])
    here_by_then = []
    [RozetkaPublic::QUESTIONS, RozetkaPublic::REVIEWS].each do |address|
      stub_request(:get, address).with(query: hash_including({})).to_return do
        here_by_then << account.messages.incoming.pluck(:content)
        rozetka_failure(1010)
      end
    end

    reading

    expect(here_by_then).to eq([['Where is my lamp?']] * 2)
    expect(shop.reload).to have_attributes(status: 'connected', problem: nil, missing_right: nil)
    expect(shop.feeds.where(problem: 'right_missing').pluck(:key)).to match_array(%w[questions reviews])
  end

  it 'asks for nothing public while Rozetka wants to be left alone, and has it all afterwards' do
    item_comments << item_comment(1, 'Is it warm?', now)
    stub_request(:get, RozetkaChats::ROZETKA_SEARCH).with(query: hash_including({})).to_return(rozetka_answer(:throttled))
    reading
    expect(public_searches).to be_empty
    expect(questions).to have_attributes(polled_at: nil, failures: 0, next_poll_at: be > now)

    stub_rozetka_search
    travel(1.hour)
    reading
    expect(texts_of('item-comment:1')).to eq([['buyer', 'Is it warm?', 'published']])
  end

  it 'has the other list go on when one fails' do
    item_comments << item_comment(1, 'Is it warm?', now)
    market_reviews << market_review(1, 'All fine', now)
    stub_request(:get, RozetkaPublic::QUESTIONS).with(query: hash_including({})).to_return(status: 500)

    reading

    expect(shop.threads.public_entries.pluck(:external_id)).to eq(['market-review:1'])
    expect(questions.reload.failures).to eq(1)
  end

  it 'says since when a list does not come whole, also where its first page comes each time' do
    many_reviews(21)
    behind = stub_request(:get, RozetkaPublic::REVIEWS).with(query: hash_including('page' => '2')).to_return(status: 500)
    reading
    2.times do
      travel(1.hour)
      reading
    end
    reviews = shop.feeds.find_by!(key: 'reviews')
    expect(reviews).to have_attributes(problem: 'no_answer', problem_at: now, failures: 1)
    expect(shop.threads.public_entries.count).to eq(20)

    remove_request_stub(behind)
    travel(1.hour)
    reading

    expect(reviews.reload).to have_attributes(problem: nil, problem_at: nil, failures: 0)
    expect(shop.threads.public_entries.count).to eq(21)
  end

  it 'says nothing of a trouble that is over, also where the reading ends before the whole turn' do
    many_reviews(150)
    behind = stub_request(:get, RozetkaPublic::REVIEWS).with(query: hash_including('page' => '3')).to_return(status: 500)
    reading
    reviews = shop.feeds.find_by!(key: 'reviews')
    expect(reviews).to have_attributes(problem: 'no_answer', cursor: '3')

    remove_request_stub(behind)
    stub_request(:get, RozetkaPublic::REVIEWS).with(query: hash_including('page' => '4')).to_return(rozetka_answer(:throttled))
    travel(1.hour)
    reading

    expect(reviews.reload).to have_attributes(problem: nil, problem_at: nil, cursor: '4')
  end

  # A new question comes between the two pages, so the last entry of the first is
  # the first of the second as well.
  it 'counts an answer that is not shown any more once a reading, also where its entry comes on two pages' do
    waiting = comment_under(1, 2, 'Yes', now - 1.hour, shop: true, status: 'unapproved')
    item_comments << item_comment(1, 'Is it warm?', now - 1.day, children: [waiting])
    19.times { |n| item_comments << item_comment(n + 10, "Question #{n}", now - n.minutes) }
    item_comments << item_comment(50, 'An older one', now - 2.days)
    reading
    item_comments.first[:children].clear
    allow(self).to receive(:comments_page).and_wrap_original do |page, asked|
      item_comments << item_comment(60, 'Is it new?', Time.current) if asked['page'] == '2' && item_comments.size == 21
      page.call(asked)
    end
    answer = public_entry('item-comment:1').public_texts.find_by!(author: 'shop')

    travel(15.minutes)
    reading
    expect(pages(:questions)).to eq([1, 2, 1, 2])
    expect(answer.reload).to have_attributes(state: 'in_review', reason: 'missed')

    travel(15.minutes)
    reading
    expect(answer.reload).to have_attributes(state: 'blocked', reason: 'gone')
  end

  describe 'beside the chats' do
    let(:chats) { shop.feeds.where(key: %w[orders items]) }
    let(:public_lists) { shop.feeds.where(key: %w[questions reviews]) }

    def filed(connection = shop)
      connection.inbox.messages.incoming.pluck(:content)
    end

    # Of these fifteen calls a minute twelve are for reading: a shop's two lists of
    # chats and ten pages of what everybody reads.
    it 'leaves calls of the minute for the chats of the other shops, and goes on in the next minute' do
      allow(Inclamo::Marketplaces::Adapters::Rozetka).to receive(:requests_per_minute).and_return(15)
      other = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'rozetka', started_at: now - 1.hour,
                                                                                connected_at: now - 1.hour)
      many_reviews(100)
      100.times { |n| item_comments << item_comment(n + 1, "Question #{n + 1}", now - n.minutes) }
      reading
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Where is my lamp?', now)])

      reading(other)

      expect(filed(other)).to eq(['Where is my lamp?'])
      expect(public_lists.pluck(:next_poll_at)).to all(be_between(now + 1.minute, now + 80.seconds))
      expect(public_lists.pluck(:failures, :problem).uniq).to eq([[0, nil]])

      before = shop.threads.public_entries.count
      travel(80.seconds)
      Inclamo::Marketplaces::Poll.call(shop.id, public_lists.ids, Time.current)
      expect(shop.threads.public_entries.count).to be > before
    end

    # The dispatcher has given them their next turn.
    it 'puts off a public list alone when the calls for public pages are used up' do
      chats.update_all(next_poll_at: now + 10.seconds)
      allow(Inclamo::Marketplaces::Adapters::Rozetka).to receive(:requests_per_minute).and_return(5)

      reading

      expect(public_searches).to be_empty
      expect(chats.pluck(:next_poll_at)).to all(eq(now + 10.seconds))
      expect(public_lists.pluck(:next_poll_at)).to all(be_between(now + 1.minute, now + 80.seconds))
    end

    it 'costs them no turn when they fall due while the public lists are being read' do
      shop.update!(last_success_at: now)
      many_reviews(21)
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Where is my lamp?', now)])
      # As the dispatcher leaves the lists it has handed out.
      chats.update_all(next_poll_at: now + 1.minute)
      public_lists.update_all(next_poll_at: now + 15.minutes)
      allow(self).to receive(:reviews_page).and_wrap_original do |page, asked|
        Inclamo::Marketplaces::Poll.call(shop.id, chats.ids, Time.current) if asked['page'] == '1'
        page.call(asked)
      end

      Inclamo::Marketplaces::Poll.call(shop.id, public_lists.ids, Time.current)
      travel(1.second)
      dispatch

      expect(filed).to eq(['Where is my lamp?'])
    end

    it 'has no turn made up for that a list has had, or that waits because the list fails' do
      had, failing = chats.order(:id).to_a
      had.update!(polled_at: now, next_poll_at: now + 1.minute)
      failing.update!(failures: 2, next_poll_at: now + 8.minutes)
      allow(Redis::Alfred).to receive(:set).and_return(false)

      Inclamo::Marketplaces::Poll.call(shop.id, chats.ids, now)

      expect([had, failing].map { |row| row.reload.next_poll_at }).to eq([now + 1.minute, now + 8.minutes])
    end
  end

  describe 'where the operator has not switched it on' do
    around { |example| with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: nil) { example.run } }

    it 'reads the chats of a shop and asks for nothing public, and shows nothing' do
      item_comments << item_comment(1, 'Is it warm?', now)
      expect(shop.feeds.pluck(:key)).to match_array(%w[orders items])

      dispatch
      reading

      expect(rozetka_searches).not_to be_empty
      expect(public_searches).to be_empty
      expect(shop.feeds.pluck(:key)).to match_array(%w[orders items])
      expect(shop.threads).to be_empty
    end

    it 'gives a shop that was connected before both lists once he does, within a quarter of an hour' do
      item_comments << item_comment(1, 'Is it warm?', now)
      shop
      dispatch
      expect(public_searches).to be_empty

      travel(30.seconds)
      with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: 'rozetka') do
        dispatch
        travel(15.minutes)
        dispatch
      end

      expect(texts_of('item-comment:1')).to eq([['buyer', 'Is it warm?', 'published']])
      expect(shop.feeds.pluck(:key)).to match_array(%w[orders items questions reviews])
    end

    # All shops get them within a minute, and would otherwise ask for them together
    # for hours.
    it 'spreads the first turns of these lists over their quarter of an hour' do
      connections = create_list(:inclamo_marketplace_connection, 20, :with_inbox, :with_feeds, platform: 'rozetka')
      with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: 'rozetka') { connections.each(&:add_new_feeds!) }

      turns = Inclamo::MarketplaceFeed.where(connection_id: connections.map(&:id), key: %w[questions reviews]).pluck(:next_poll_at)

      expect(turns.size).to eq(40)
      expect(turns.min).to be_between(now, now + 5.minutes)
      expect(turns.max).to be_between(now + 10.minutes, now + 15.minutes)
    end

    it 'reads nothing public of a shop whose lists were read before he switched it off' do
      with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: 'rozetka') { reading }
      public_searches.clear
      travel(1.hour)

      dispatch
      reading

      expect(public_searches).to be_empty
    end
  end
end
