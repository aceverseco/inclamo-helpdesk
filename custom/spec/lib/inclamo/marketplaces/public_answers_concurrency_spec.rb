# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/rozetka_public')

# Two at one question in the same moment, each with a database connection of its
# own.
RSpec.describe Inclamo::Marketplaces::PublicAnswers do
  self.use_transactional_tests = false

  include_context 'with public texts on Rozetka'

  let(:entry) { public_entry('item-comment:1') }
  let(:seen) { seen_of('item-comment:1') }

  before do
    item_comments << item_comment(1, 'Is it warm?', now - 1.hour)
    reading
    seen
  end

  after do
    Inclamo::MarketplaceConnection.where(account_id: account.id).delete_all
    remove_account(account)
  end

  def give(text, press)
    described_class.new(Inclamo::MarketplaceThread.find(entry.id), user: nil).give(text, operation_id: press, seen: seen)
    :given
  rescue described_class::Refused => e
    e.code
  end

  it 'gives the answer of one, and shows it to the other first' do
    # The first has looked at everything and is about to write its answer down.
    waited, *became = one_held(Inclamo::Marketplaces::PublicChecks, :next_look_at, -> { give('Yes', 'one') }, -> { give('It is', 'two') })

    expect(waited).to be(true)
    expect(became).to eq(%i[given changed])
    expect(public_answers.map { |_path, said| said['text'] }).to eq(['Yes'])
  end

  it 'gives one answer for a press that arrives twice' do
    expect(together(-> { give('Yes', 'one') }, -> { give('Yes', 'one') })).to eq(%i[given given])
    expect(public_answers.size).to eq(1)
    expect(entry.public_texts.count).to eq(2)
  end

  it 'writes the answer down where others see it before it leaves, and holds no transaction meanwhile' do
    seen_then = nil
    stub_request(:post, RozetkaPublic::ANSWER).to_return do |request|
      seen_then = [apart { Inclamo::MarketplacePublicText.where(thread_id: entry.id).pluck(:state) }.value,
                   Inclamo::MarketplacePublicText.connection.transaction_open?]
      rozetka_success(comment: take_comment(JSON.parse(request.body)))
    end

    give('Yes', 'one')

    expect(seen_then).to eq([%w[published sending], false])
  end

  it 'has one row for an answer that a reading brings before Rozetka has named it' do
    taking = -> { give('Yes', 'one') }
    stub_request(:post, RozetkaPublic::ANSWER).to_return do |request|
      child = take_comment(JSON.parse(request.body))
      # Rozetka changed its words, so the reading does not know it again.
      item_comments.first[:children].first[:text] = 'Yes, of course'
      apart { reading(Inclamo::MarketplaceConnection.find(shop.id)) }.value
      rozetka_success(comment: child)
    end

    taking.call

    expect(entry.public_texts.where(author: 'shop').map { |row| [row.external_id, row.text, row.state] }).to eq([%w[9001 Yes in_review]])
  end
end
