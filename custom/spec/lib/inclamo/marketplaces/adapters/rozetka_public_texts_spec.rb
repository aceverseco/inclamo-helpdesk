# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_public')

# How the questions and reviews everybody reads on Rozetka are read and answered
# (capability rozetka-questions-and-reviews). Every number, name and key is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Rozetka do
  include_context 'with a shop on Rozetka'
  include RozetkaPublic

  let(:questions) { described_class.feeds(connection).find { |feed| feed.key == 'questions' } }
  let(:reviews) { described_class.feeds(connection).find { |feed| feed.key == 'reviews' } }
  let(:since) { now - 30.days }

  before { stub_rozetka_public }

  def page(feed = questions, number: 1)
    rozetka.public_page(feed, number: number, since: since)
  end

  def entry(feed = questions)
    page(feed).entries.sole
  end

  def states(field, *statuses)
    statuses.map do |status|
      item_comments.replace([item_comment(1, 'Is it warm?', now, field => status)])
      entry.texts.first.state
    end
  end

  it 'has a list of questions and one of reviews beside the chats, each read every fifteen minutes' do
    expect(described_class.feeds(connection).select(&:public).map { |feed| [feed.key, feed.seconds, feed.right] })
      .to eq([['questions', 900, :questions_and_reviews], ['reviews', 900, :questions_and_reviews]])
    expect(described_class).to be_public_texts
    expect(Inclamo::Marketplaces::Adapters::Prom).not_to be_public_texts
  end

  describe 'questions and reviews of products' do
    it 'asks for the latest written since a day, with what stands under them, page by page' do
      page(number: 2)

      expect(public_searches).to eq([[:questions, { 'sort' => '-created', 'expand' => 'children,attachments', 'page' => '2',
                                                    'createdFrom' => '2026-11-28' }]])
    end

    it 'gives a question with its product and what was written under it, in the order of time' do
      later = [comment_under(1, 3, 'Thank you', now - 1.hour), comment_under(1, 2, 'Yes', now - 2.hours, shop: true)]
      item_comments << item_comment(1, 'Is it &quot;warm&quot;?', now - 1.day, children: later)

      expect(entry).to have_attributes(external_id: 'item-comment:1', kind: 'question', written_at: now - 1.day, published?: true)
      expect(entry.subject.to_h).to eq(type: 'product', id: '501', title: 'Лампа "Приклад"', url: 'https://rozetka.com.ua/ua/501/p501/')
      expect(entry.texts.map { |text| [text.external_id, text.author, text.author_name, text.text, text.state, text.written_at] })
        .to eq([['1', 'buyer', 'Pat Example', 'Is it "warm"?', :published, now - 1.day], ['2', 'shop', nil, 'Yes', :published, now - 2.hours],
                ['3', 'buyer', 'Pat Example', 'Thank you', :published, now - 1.hour]])
    end

    it 'gives a review with its mark, what is good and bad, and how many pictures it has' do
      pictures = [{ id: 1, href: 'https://img.example.com/1.jpg', type: 'images' }, { id: 2, href: 'https://img.example.com/2.jpg', type: 'images' }]
      item_comments << item_comment(1, '', now, type: 'comment', mark: 4, dignity: 'Bright', shortcomings: 'Heavy', attachments: pictures)

      expect(entry).to have_attributes(kind: 'review')
      expect(entry.texts.sole).to have_attributes(text: nil, details: { 'mark' => 4, 'advantages' => 'Bright', 'shortcomings' => 'Heavy',
                                                                        'pictures' => 2 })
    end

    it 'takes for published what buyers see, for blocked each kind of a block, and the rest as in review' do
      expect(states(:status, 'active', 'auto_activated')).to eq(%i[published published])
      expect(states(:status, 'locked', 'locked_by_word', 'locked_by_complaint', 'locked_by_complaint_auto', 'locked_by_ip')).to all(eq(:blocked))
      expect(states(:status, 'unapproved', 'postponed', 'a_new_one')).to all(eq(:in_review))
    end

    it 'takes nothing that belongs under another for one of its own' do
      item_comments << item_comment(2, 'Thank you', now, parent_id: 1)

      expect(page.entries).to be_empty
    end
  end

  describe 'reviews of the shop' do
    it 'asks for the latest, twenty a page: the search knows no day' do
      page(reviews, number: 3)

      expect(public_searches).to eq([[:reviews, { 'sort' => '-created_at', 'pageSize' => '20', 'page' => '3' }]])
    end

    it 'gives a review with its votes and the answer to it, and no product' do
      market_reviews << market_review(1, 'All fine', now - 1.day, reply: review_reply(4, 1, 'Thank you', now))

      expect(entry(reviews)).to have_attributes(external_id: 'market-review:1', kind: 'review', subject: nil, written_at: now - 1.day)
      expect(entry(reviews).texts.map(&:external_id)).to eq(%w[review:1 reply:4])
      expect(entry(reviews).texts.first)
        .to have_attributes(author_name: 'Pat Example Petrovych', text: 'All fine', state: :published,
                            details: { 'opinion' => 'like', 'votes' => { 'convenience' => 'excellent', 'manager' => 'good', 'payment' => 'middle' } })
      expect(entry(reviews).texts.last).to have_attributes(author: 'shop', author_name: nil, text: 'Thank you', state: :published)
    end

    it 'takes what stands under a review for the buyer\'s where Rozetka says so, with the name he is erased by' do
      market_reviews << market_review(1, 'All fine', now - 1.day, reply: review_reply(4, 1, 'Still broken', now, user_type: 2))

      expect(entry(reviews).texts.last).to have_attributes(external_id: 'reply:4', author: 'buyer', author_name: 'Pat Example Petrovych',
                                                           text: 'Still broken', state: :published)
    end

    it 'has the words a buyer wrote of the goods, the service and the delivery along with those of the review' do
      market_reviews.push(market_review(1, 'All fine', now, review_convenience: 'As shown', review_delivery: 'Two weeks &quot;on the way&quot;'),
                          market_review(2, nil, now - 1.hour, review_manager: 'Nobody answered'), market_review(3, '', now - 2.hours))

      expect(page(reviews).entries.map { |one| one.texts.sole.text })
        .to eq([%(All fine\n\nAs shown\n\nTwo weeks "on the way"), 'Nobody answered', nil])
    end

    it 'reads the states of a review and of an answer, and why one was blocked' do
      found = [['new', 1], ['waits_for_approve', 2], ['locked', 3], ['locked_by_badwords', 5], ['active', 4]].map do |status, reply|
        market_reviews.replace([market_review(1, 'Hm', now, status: status, reply: review_reply(4, 1, 'Ok', now, status: reply, reason: 'A link'))])
        entry(reviews).texts.map { |text| [text.state, text.reason] }
      end

      expect(found).to eq([[[:in_review, nil], [:in_review, nil]], [[:in_review, nil], [:in_review, nil]], [[:blocked, nil], [:blocked, 'A link']],
                           [[:blocked, nil], [:blocked, 'A link']], [[:published, nil], [:published, nil]]])
    end

    it 'leaves out one written before that day, and ends the list with it' do
      market_reviews.push(market_review(1, 'New', now - 29.days), market_review(2, 'Old', now - 31.days))

      expect(page(reviews)).to have_attributes(last: true)
      expect(page(reviews).entries.map(&:external_id)).to eq(['market-review:1'])
    end
  end

  it 'gives twenty-one in two pages, and knows the last one' do
    21.times { |n| market_reviews << market_review(n + 1, 'Fine', now - n.hours) }

    first, second = [1, 2].map { |number| page(reviews, number: number) }

    expect([first.entries.size, first.last, second.entries.size, second.last]).to eq([20, false, 1, true])
  end

  it 'knows the last page also where Rozetka does not say how many there are' do
    stub_request(:get, RozetkaPublic::QUESTIONS).with(query: hash_including({}))
                                                .to_return(rozetka_success(itemComments: [item_comment(1, 'Hm', now)]))

    expect(page).to have_attributes(last: true)
  end

  it 'takes no email, phone, order or number of an author' do
    item_comments << item_comment(1, 'Is it warm?', now, children: [comment_under(1, 2, 'Yes', now, shop: true)])
    market_reviews << market_review(1, 'All fine', now, reply: review_reply(4, 1, 'Thank you', now))

    taken = [questions, reviews].map { |feed| page(feed).to_h.to_s + entry(feed).texts.map(&:to_h).to_s }.join

    expect(taken).to include('Is it warm?', 'All fine')
    RozetkaPublic::NOT_KEPT.each { |private_one| expect(taken).not_to include(private_one) }
  end

  it 'prints neither a text nor a name' do
    item_comments << item_comment(1, 'Is it warm?', now)

    expect([entry.texts.first.inspect, entry.inspect, page.to_s].join).not_to match(/warm|Pat/)
  end

  describe '#public_entry' do
    it 'searches for the one, and opens none' do
      item_comments.push(item_comment(1, 'One', now), item_comment(2, 'Two', now))
      market_reviews.push(market_review(1, 'Three', now), market_review(2, 'Four', now))

      expect(rozetka.public_entry('item-comment:2').texts.sole.text).to eq('Two')
      expect(rozetka.public_entry('market-review:1').texts.sole.text).to eq('Three')
      expect(public_searches.map { |list, asked| [list, asked.slice('commentId', 'id')] })
        .to eq([[:questions, { 'commentId' => '2' }], [:reviews, { 'id' => '1' }]])
    end

    it 'says that there is none, and takes no other for it' do
      expect(rozetka.public_entry('item-comment:5')).to be_nil
      stub_request(:get, RozetkaPublic::QUESTIONS).with(query: hash_including({}))
                                                  .to_return(rozetka_success(itemComments: [item_comment(1, 'Hm', now)]))
      expect(rozetka.public_entry('item-comment:5')).to be_nil
    end
  end

  describe '#answer' do
    let(:question) { build(:inclamo_marketplace_thread, :question, external_id: 'item-comment:1') }
    let(:review) { build(:inclamo_marketplace_thread, :shop_review, external_id: 'market-review:1') }

    before do
      item_comments << item_comment(1, 'Is it warm?', now)
      market_reviews << market_review(1, 'All fine', now)
    end

    def answer(entry, text = 'Yes, it is.')
      rozetka(:reply).answer(entry, text)
    end

    it 'gives an answer to a question under it, and tells its number and that it is in review' do
      expect(answer(question)).to have_attributes(external_id: '9001', state: :waiting, reason: nil)
      expect(public_answers)
        .to eq([['/item-comments/create-comment', { 'parent_id' => 1, 'text' => 'Yes, it is.', 'item_id' => 501, 'is_reade' => 1 }]])
      expect(public_searches).to be_empty
    end

    it 'gives an answer to a review of the shop with the number of its order, asked for at that moment' do
      expect(answer(review)).to have_attributes(external_id: 'reply:9001', state: :waiting)
      expect(public_answers).to eq([['/market-review-replies/reply', { 'market_review_id' => 1, 'order_id' => 880_088, 'comment' => 'Yes, it is.' }]])
      expect(public_searches).to eq([[:reviews, { 'sort' => '-created_at', 'pageSize' => '20', 'id' => '1' }]])
    end

    it 'says which error Rozetka answered with, for both' do
      expected = { wrong_key: errors::Unauthorized, no_right: errors::Forbidden, refused: errors::Refused, throttled: errors::Throttled,
                   broken: errors::Unavailable, nonsense: errors::InvalidResponse }

      expected.each do |how, error|
        [RozetkaPublic::ANSWER, RozetkaPublic::REPLY].each { |address| stub_request(:post, address).to_return(rozetka_answer(how)) }

        expect { answer(question) }.to raise_error(error), how.to_s
        expect { answer(review) }.to raise_error(error), how.to_s
      end
    end

    it 'names the right a role lacks, and passes on why an answer was not taken' do
      stub_request(:post, RozetkaPublic::ANSWER).to_return(rozetka_failure(1010), rozetka_failure(1005, description: 'No links, please'))

      expect { answer(question) }.to raise_error(errors::Forbidden) { |error| expect(error.right).to eq(:questions_and_reviews) }
      expect { answer(question) }.to raise_error(errors::Refused) { |error| expect(error.reason).to eq('No links, please') }
    end

    it 'does not know what became of an answer without a number, or after which the connection broke' do
      stub_request(:post, RozetkaPublic::ANSWER).to_return(rozetka_success(comment: { id: nil, status: 'unapproved' })).then.to_timeout
      stub_request(:post, RozetkaPublic::REPLY).to_return(rozetka_success(status: 1)).then.to_timeout

      [question, review].product([1, 2]).each do |entry, _time|
        expect { answer(entry) }.to(raise_error { |error| expect(error).to be_a(errors).and(be_outcome_unknown) })
      end
    end

    it 'knows that nothing has left where the order of a review could not be asked for' do
      stub_request(:get, RozetkaPublic::REVIEWS).with(query: hash_including({})).to_timeout

      expect { answer(review) }.to(raise_error { |error| expect(error).not_to be_outcome_unknown })
      market_reviews.clear
      stub_rozetka_public
      expect { answer(review) }.to raise_error(errors::NotFound)
      expect(public_answers).to be_empty
    end
  end
end
