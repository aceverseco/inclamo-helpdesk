# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/comment_agent_stubs')

# What leaves the helpdesk for the AI service, to the last key.
RSpec.describe Inclamo::Meta::TurnPayload do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:setup) { set_up_comments(inbox) }
  let(:store) { MetaCommentStubs::STORE }
  let(:bob) { MetaCommentStubs::BOB }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def payload(comment, **facts)
    turn = ai_turn(comment, state: 'asked', text: nil, category: nil, language: nil, **facts)
    [turn, described_class.new(turn, Inclamo::Meta::PostFacts.of(comment.thread.post)).to_h]
  end

  def later(minutes)
    MetaCommentStubs::WRITTEN_AT + minutes.minutes
  end

  it 'has the questions, the thread before them, the post and its product, and nothing else' do
    bind_product(account)
    stub_product
    take_comments(setup, remote_comment('1001_1', text: 'Hello'),
                  remote_comment('1001_2', by: store, text: 'Hi Alice!', at: later(1), parent_id: '1001_1'),
                  remote_comment('1001_3', by: bob, text: 'Bob has a secret', at: later(2)),
                  remote_comment('1001_4', text: 'How much?', at: later(3)))
    question = stored_comment(setup, '1001_4')

    turn, told = payload(question)

    expect(told).to eq(
      turn_id: turn.uuid, asked_by: 'comment', source: { network: 'facebook', name: 'Example Boots' },
      post: {
        kind: 'post', caption: 'Winter boots are back', permalink: 'https://www.facebook.com/example/posts/1', published_at: '2026-11-20T10:00:00Z',
        product: { title: 'Winter boots', url: CommentAgentStubs::PRODUCT_URL, price: '99.00', currency: 'EUR', available: true,
                   options: [{ name: 'Size', values: ['42'] }] },
        link: nil
      },
      comments: [{ id: question.id, text: 'How much?', written_at: '2026-12-02T10:03:00Z' }],
      earlier: [{ from: 'shopper', text: 'Hello', written_at: '2026-12-02T10:00:00Z' },
                { from: 'store', text: 'Hi @…!', written_at: '2026-12-02T10:01:00Z' }],
      reply: { max_length: 7985, language: nil }
    )
  end

  it 'names no shopper, neither the author nor whom they or the store call' do
    alice = ['5001', 'Alice Example']
    take_comments(setup, remote_comment('1001_1', by: alice, text: 'Alice Example here, @bob.b said you have it'),
                  remote_comment('1001_2', by: store, text: 'Dear Alice, ask @bob.b. ALICE EXAMPLE is not Aliceson', at: later(1),
                                           parent_id: '1001_1'),
                  remote_comment('1001_3', by: alice, text: 'And the price? @bob.b', at: later(2)))

    _, told = payload(stored_comment(setup, '1001_3'))

    expect(told[:earlier].pluck(:text)).to eq(['@… here, @… said you have it', 'Dear @…, ask @… @… is not Aliceson'])
    expect(told[:comments].sole[:text]).to eq('And the price? @…')
    expect(told.to_json).not_to match(/alice example|bob|5001|5002|1001_|100000000000001|token/i)
  end

  it 'names nobody that Facebook has tagged, whose name stands there without a sign' do
    take_comments(setup, remote_comment('1001_1', text: 'Bob Example look, how much? And Carol?', tagged: [[0, 11], [32, 5]]))

    _, told = payload(stored_comment(setup, '1001_1'))

    expect(told[:comments].sole[:text]).to eq('@… look, how much? And @…?')
  end

  it 'names nobody and has no address of theirs, however it is written' do
    take_comments(setup, remote_comment('1001_1', by: ['5001', 'Олена Приклад'], text: 'Дивись.@bob.b, @@bob.b скільки? Я bob@example.com'),
                  remote_comment('1001_2', by: store, text: 'Доброго дня, Олено! Олені ми раді. Оленка теж', at: later(1), parent_id: '1001_1'),
                  remote_comment('1001_3', by: ['5001', 'Олена Приклад'], text: 'А ціна?', at: later(2)))

    _, told = payload(stored_comment(setup, '1001_3'))

    expect(told[:earlier].pluck(:text)).to eq(['Дивись.@…, @@… скільки? Я @…', 'Доброго дня, @…! @… ми раді. @… теж'])
  end

  it 'leaves out what is hidden, deleted or said to somebody else' do
    take_comments(setup, remote_comment('1001_1', text: 'First'), remote_comment('1001_2', text: 'Hidden', hidden: true, at: later(1)),
                  remote_comment('1001_3', by: bob, text: 'Me too', at: later(2)),
                  remote_comment('1001_4', text: 'You are right, Bob', parent_id: '1001_3', named: [bob.first], at: later(3)),
                  remote_comment('1001_5', text: 'Gone', at: later(4)), remote_comment('1001_6', text: 'How much?', at: later(5)))
    Inclamo::Meta::CommentIntake.new(setup).remove('1001_5', at: Time.current)

    _, told = payload(stored_comment(setup, '1001_6'))

    expect(told[:earlier].pluck(:text)).to eq(['First'])
  end

  it 'has all the questions of the turn, the last twenty things said before them and a caption of a sensible length' do
    said = Array.new(24) { |index| remote_comment("1001_#{index}", text: "Question #{index}", at: later(index)) }
    take_comments(setup, *said, publication: comment_publication(setup, caption: 'a' * 5000))
    covers = setup.comments.order(:written_at).last(2)

    _, told = payload(covers.last, covers: covers.map(&:id))

    expect(told[:comments].pluck(:text)).to eq(['Question 22', 'Question 23'])
    expect(told[:earlier].pluck(:text)).to eq((2..21).map { |index| "Question #{index}" })
    expect(told[:post][:caption].length).to eq(2200)
  end

  it 'has the address that was chosen instead of a product, and says nothing of a product the store does not speak of' do
    bind_link(account, 'https://example.com/sale')
    take_comments(setup, remote_comment('1001_1'))
    _, told = payload(stored_comment(setup, '1001_1'))
    expect(told[:post]).to include(product: nil, link: 'https://example.com/sale')
  end

  it 'leaves room on Instagram for the name a reply begins with there' do
    instagram = set_up_comments(inbox, network: 'instagram')
    take_comments(instagram, remote_comment('18001', by: MetaCommentStubs::INSTAGRAM_ALICE),
                  remote_comment('18002', by: MetaCommentStubs::INSTAGRAM_BOB, parent_id: '18001', named: ['example.boots']))

    _, told = payload(stored_comment(instagram, '18002'))

    expect(told[:reply]).to eq(max_length: 2200 - '@bob_b '.length - ' (AI assistant)'.length, language: nil)
    expect(told[:source]).to eq(network: 'instagram', name: 'Example Boots')
  end
end
