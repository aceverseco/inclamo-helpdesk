# frozen_string_literal: true

require Rails.root.join('custom/spec/support/rozetka_chats')

# What everybody reads of a shop on Rozetka, as the specs of the public texts see
# it: `item_comments` and `market_reviews` are what the shop has there, and the
# searches answer from them as the API's pages say. An answer that is taken is
# put under what it answers, in review. Every id, name and number is made up, and
# the personal data an answer has beside what we need is there to be looked for.
module RozetkaPublic
  include RozetkaChats

  API = RozetkaChats::ROZETKA_API
  QUESTIONS = "#{API}/item-comments/search".freeze
  ANSWER = "#{API}/item-comments/create-comment".freeze
  REVIEWS = "#{API}/market-reviews/search".freeze
  REPLY = "#{API}/market-review-replies/reply".freeze
  # What of these answers may be neither kept nor shown.
  NOT_KEPT = ['pat@example.com', '+15005550177', '700700', '880088', 'TTN-for-specs', 'Example Street 5'].freeze

  def item_comments
    @item_comments ||= []
  end

  def market_reviews
    @market_reviews ||= []
  end

  # Of the answers Rozetka takes, from 9001 on; also for two that ask at once.
  def numbers
    @numbers ||= Concurrent::AtomicFixnum.new(9000)
  end

  # A question unless `type` says otherwise; `mark` and the like are a review's.
  def item_comment(id, text, at, type: 'question', children: [], **fields)
    { id: id, record_id: 501, name: 'Pat Example', email: 'pat@example.com', parent_comment_id: '0', user_id: 700_700, text: text, status: 'active',
      created: kyiv(at), changed: kyiv(at), mark: 0, dignity: '', shortcomings: '', record: { id: 501, title: 'Example Lamp' }, children: children,
      parent_id: 0, item: { id: 501, name: 'Example Lamp', name_ua: 'Лампа &quot;Приклад&quot;', url: 'https://rozetka.com.ua/ua/501/p501/' },
      type: type, orders_id: 880_088, attachments: [], allow_html: 0 }.merge(fields)
  end

  # What stands under one: of a buyer, or with `shop` an answer.
  def comment_under(parent, id, text, at, shop: false, status: 'active')
    { name: shop ? 'Example Shop' : 'Pat Example', id: id, text: text, status: status, created: at && kyiv(at), is_market: shop ? 1 : 0,
      seller_id: shop ? 39 : nil, parent_id: parent }
  end

  def market_review(id, text, at, reply: nil, **fields)
    { id: id, order_id: 880_088, user: 'Pat Example Petrovych', comment: text, created_at: kyiv(at),
      vote_convenience: 'excellent', vote_manager: 'good',
      vote_delivery: nil, vote_payment: 'middle', review_convenience: nil, review_manager: nil, review_delivery: nil,
      vote: 'like', status: 'active', reply: reply,
      order: { id: 880_088, user_phone: '+15005550177', ttn: 'TTN-for-specs', delivery: { street: 'Example Street 5' } } }.merge(fields)
  end

  # `status` 1 and 2 are in review, 3 and 5 blocked, 4 published; `user_type` 1 is
  # the shop, 2 the buyer.
  def review_reply(id, review, text, at, status: 4, reason: nil, user_type: 1)
    { id: id, order_id: 880_088, market_review_id: review, type: 1, comment: text, reason: reason, status: status, created_at: kyiv(at),
      user_type: user_type }
  end

  # The searches that were answered, [list, query] in their order.
  def public_searches
    @public_searches ||= []
  end

  # What Rozetka was given: [path, body].
  def public_answers
    @public_answers ||= []
  end

  # Chats without a message, and both public lists.
  def stub_rozetka_public
    [public_searches, public_answers, numbers] # There before several threads ask for them.
    stub_rozetka_search
    stub_list(:questions, QUESTIONS) { |asked| comments_page(asked) }
    stub_list(:reviews, REVIEWS) { |asked| reviews_page(asked) }
    stub_taking(ANSWER) { |said| { comment: take_comment(said) } }
    stub_taking(REPLY) { |said| take_reply(said) }
  end

  def take_comment(said)
    child = comment_under(said['parent_id'], numbers.increment, said['text'], Time.current, shop: true, status: 'unapproved')
    item_comments.find { |row| row[:id] == said['parent_id'] }[:children].unshift(child)
    child.merge(created: nil)
  end

  def take_reply(said)
    reply = review_reply(numbers.increment, said['market_review_id'], said['comment'], Time.current, status: 1)
    market_reviews.find { |row| row[:id] == said['market_review_id'] }[:reply] = reply
  end

  private

  def stub_list(name, address)
    stub_request(:get, address).with(query: hash_including({})).to_return do |request|
      public_searches << [name, Rack::Utils.parse_query(request.uri.query)]
      rozetka_success(yield(public_searches.last.last))
    end
  end

  def stub_taking(address)
    stub_request(:post, address).to_return do |request|
      public_answers << [URI(address).path, JSON.parse(request.body)]
      rozetka_success(yield(public_answers.last.last))
    end
  end

  def comments_page(asked)
    found = item_comments.select do |row|
      [nil, row[:id].to_s].include?(asked['commentId']) && row[:created][0, 10] >= asked['createdFrom'].to_s
    end
    page_of(:itemComments, found.sort_by { |row| row[:created] }.reverse, asked)
  end

  def reviews_page(asked)
    found = market_reviews.select { |row| [nil, row[:id].to_s].include?(asked['id']) }
    page_of(:marketReviews, found.sort_by { |row| row[:created_at] }.reverse, asked)
  end

  def page_of(name, found, asked)
    pages = found.each_slice(20).to_a
    { name => pages[[asked.fetch('page', 1).to_i, 1].max - 1] || [],
      :_meta => { totalCount: found.size, pageCount: pages.size, currentPage: asked.fetch('page', 1).to_i, perPage: 20 } }
  end
end

# A shop on Rozetka with its inbox and its lists, where the operator has switched
# public texts on; `reading` is one reading of all that is due. The clock stands
# still.
RSpec.shared_context 'with public texts on Rozetka' do
  include ActiveSupport::Testing::TimeHelpers
  include RozetkaPublic

  include_context 'with no marketplace calls counted'

  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:shop) do
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'rozetka', credentials: { 'token' => RozetkaChats::ROZETKA_KEY },
                                                                      started_at: now - 1.hour, connected_at: now - 1.hour)
  end
  let(:account) { shop.account }

  around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'rozetka', INCLAMO_MARKETPLACE_PUBLIC: 'rozetka', INCLAMO_E2E: nil) { example.run } }

  before do
    travel_to(now)
    stub_rozetka_public
  end

  def reading(connection = shop)
    Inclamo::Marketplaces::Poll.call(connection.id, connection.feeds.ids, Time.current)
  end

  def public_entry(name)
    shop.threads.public_entries.find_by(external_id: name)
  end

  # What an answer goes along with from a page opened now.
  def seen_of(name)
    Inclamo::Marketplaces::PublicPresenter.seen(public_entry(name).public_texts)
  end

  # [author, text, state] of all that stands under an entry.
  def texts_of(name)
    public_entry(name).public_texts.in_order.map { |text| [text.author, text.text, text.state] }
  end
end
