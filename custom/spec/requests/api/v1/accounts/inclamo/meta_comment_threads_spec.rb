# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe 'Inclamo comment threads API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, display_name: 'Oleh') }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }
  let!(:setup) { set_up_comments(inbox) }
  let(:instagram) { set_up_comments(inbox, network: 'instagram') }
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/meta/comment-threads" }
  let(:page) { "facebook:#{MetaStubs::PAGE_ID}" }
  let(:alice) { MetaCommentStubs::ALICE }
  let(:bob) { MetaCommentStubs::BOB }
  let(:store) { MetaCommentStubs::STORE }
  let(:written_at) { MetaCommentStubs::WRITTEN_AT }
  let(:nothing) { counted }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
  end

  def ask(path = '', as: agent, **params)
    get "#{url}#{path}", params: params, headers: as.create_new_auth_token
    response.parsed_body
  end

  def refresh(as: agent, **params)
    post "#{url}/refresh", params: params, headers: as.create_new_auth_token, as: :json
    response.parsed_body
  end

  def refused(code, status)
    [response.status, response.parsed_body['error']] == [status, code] && response.parsed_body['message'].present? &&
      response.parsed_body['message'].exclude?('ranslation missing')
  end

  # The numbers beside the filters, 0 where none is given.
  def counted(**numbers)
    Inclamo::Meta::CommentThreads::FILTERS.index_with { |filter| numbers.fetch(filter.to_sym, 0) }
  end

  def texts(answer)
    answer['threads'].map { |thread| thread['last_comment']['text'] }
  end

  def thread_of(id, in_setup: setup)
    stored_comment(in_setup, id).thread
  end

  def hide(id)
    stored_comment(setup, id).update!(state: 'hidden')
  end

  # Of the example Page: Alice waits, Bob was answered, Carol is hidden, Dan
  # talks to Alice, and Eve deleted what she wrote.
  def a_day_of_comments
    [
      ['1001_1', { text: 'How much are they?' }],
      ['1001_2', { by: bob, text: 'Which sizes?' }],
      ['1001_3', { by: store, text: '38 to 42', parent_id: '1001_2', parent_author_id: bob.first }],
      ['1001_4', { by: %w[5003 Carol], text: 'Buy followers' }],
      ['1001_5', { by: %w[5004 Dan], text: 'I love them', parent_id: '1001_1', parent_author_id: alice.first }],
      ['1001_6', { by: %w[5005 Eve], text: 'My number is 067' }]
    ].each_with_index { |(id, facts), minute| take_comments(setup, remote_comment(id, at: written_at + minute.minutes, **facts)) }
    hide('1001_4')
    Inclamo::Meta::CommentIntake.new(setup).remove('1001_6', at: Time.current)
  end

  describe 'the list' do
    it 'has a card for each shopper under each post, the latest first' do
      a_day_of_comments
      setup.update!(refreshed_at: Time.utc(2026, 12, 3), refresh_problem: 'permission')
      instagram

      given = ask

      expect(response).to have_http_status(:ok)
      expect(given.keys).to contain_exactly('threads', 'counts', 'next', 'sources')
      expect(given['next']).to be_nil
      expect(given['sources']).to eq(
        [{ 'id' => page, 'network' => 'facebook', 'name' => 'Example Boots', 'inbox_id' => inbox.id, 'refreshed_at' => '2026-12-03T00:00:00Z',
           'problem' => 'permission' },
         { 'id' => "instagram:#{MetaStubs::INSTAGRAM_ID}", 'network' => 'instagram', 'name' => 'Example Boots', 'inbox_id' => inbox.id,
           'refreshed_at' => nil, 'problem' => nil }]
      )
      expect(given['threads'].map { |one| [one['author']['name'], one['status'], one['last_comment']] }).to eq(
        [['Dan', 'none', { 'text' => 'I love them', 'attachment_type' => nil, 'own' => false, 'state' => 'visible' }],
         ['Carol', 'hidden', { 'text' => 'Buy followers', 'attachment_type' => nil, 'own' => false, 'state' => 'hidden' }],
         ['Bob', 'answered', { 'text' => '38 to 42', 'attachment_type' => nil, 'own' => true, 'state' => 'visible' }],
         ['Alice', 'needs_reply', { 'text' => 'How much are they?', 'attachment_type' => nil, 'own' => false, 'state' => 'visible' }]]
      )
    end

    it 'shows the post as the gallery does, with what is bound to it' do
      take_comments(setup, remote_comment('1001_1'))
      bind_publication(account, "#{MetaStubs::PAGE_ID}_1001", url: 'https://shop.example.com/boots', updated_by: agent)

      thread = ask['threads'].sole

      expect(thread).to include('id' => thread_of('1001_1').id, 'source' => page, 'network' => 'facebook', 'account_name' => 'Example Boots',
                                'last_comment_at' => '2026-12-02T10:00:00Z')
      ref = thread['post']['ref']
      expect(Inclamo::Meta::PublicationRef.read(account.id, ref).to_h)
        .to eq(network: 'facebook', source_id: MetaStubs::PAGE_ID, publication_id: "#{MetaStubs::PAGE_ID}_1001")
      expect(thread['post']['publication'].except('binding')).to eq(
        'ref' => ref, 'id' => "#{MetaStubs::PAGE_ID}_1001", 'source' => page, 'network' => 'facebook', 'type' => 'post',
        'caption' => 'Winter boots are back', 'account_name' => 'Example Boots', 'permalink' => 'https://www.facebook.com/example/posts/1',
        'preview_url' => 'https://scontent.example.com/boots.jpg', 'published_at' => '2026-11-20T10:00:00Z', 'bindable' => true
      )
      expect(thread['post']['publication']['binding']).to include('revision' => 1, 'url' => 'https://shop.example.com/boots', 'product' => nil,
                                                                  'updated_by' => { 'id' => agent.id, 'name' => 'Oleh' })

      stub_example_page
      stub_example_instagram
      get "/api/v1/accounts/#{account.id}/inclamo/meta/publications", headers: agent.create_new_auth_token
      expect(thread['post']['publication'].keys).to match_array(response.parsed_body['publications'].first.keys)
    end

    it 'counts what each filter shows, for the same search and source' do
      a_day_of_comments
      take_comments(instagram, remote_comment('18001', by: MetaCommentStubs::INSTAGRAM_ALICE, text: 'How much?'))

      [{}, { query: 'how much' }, { source: page }, { source: page, query: 'e' }, { query: 'nobody said this' }].each do |question|
        rows = Inclamo::Meta::CommentThreads::FILTERS.index_with { |filter| ask(**question, filter: filter)['threads'] }
        expect(ask(**question)['counts']).to eq(rows.transform_values(&:size)), question.inspect
        expect(rows.slice('needs_reply', 'answered').flat_map { |filter, found| found.pluck('status').uniq - [filter] }).to eq([])
      end
      expect(ask['counts']).to eq(counted(all: 5, needs_reply: 2, answered: 1, hidden: 1))
    end

    it 'has one thread waiting for a reply as long as one of its questions waits' do
      take_comments(setup, remote_comment('1001_1'), remote_comment('1001_2', by: store, text: '99', at: written_at + 1.minute, parent_id: '1001_1',
                                                                              parent_author_id: alice.first))
      expect(ask['threads'].sole['status']).to eq('answered')

      take_comments(setup, remote_comment('1001_3', text: 'And in brown?', at: written_at + 2.minutes))
      expect(ask['counts']).to eq(counted(all: 1, needs_reply: 1))

      hide('1001_3')
      expect(ask['counts']).to eq(counted(all: 1, answered: 1, hidden: 1))
      expect(ask(filter: 'hidden')['threads'].sole['status']).to eq('answered')
    end

    it 'does not take a hidden question nobody answered for an answered one' do
      take_comments(setup, remote_comment('1001_1'))
      hide('1001_1')

      expect(ask['counts']).to eq(counted(all: 1, hidden: 1))
    end

    it 'finds a thread by the name, a comment or the post, in any case and any alphabet' do
      take_comments(setup, remote_comment('1001_1', by: %w[5010 Олена], text: 'Скільки коштує 100% вовна?'),
                    remote_comment('1001_2', by: bob, text: 'Which sizes?', at: written_at + 1.minute))
      take_comments(setup, remote_comment('1002_1', text: 'Nice', at: written_at + 2.minutes),
                    publication: comment_publication(setup, '1002', caption: 'Літні сандалі'))

      wool = 'Скільки коштує 100% вовна?'
      found = { 'оЛЕНА' => [wool], '  100% вовна ' => [wool], 'sizes' => ['Which sizes?'], 'САНДАЛІ' => ['Nice'],
                'winter  boots' => ['Which sizes?', wool], '%' => [wool], '_' => [], "' OR 1=1 --" => [], ':pattern' => [] }

      expect(found.keys.index_with { |query| texts(ask(query: query)) }).to eq(found)
    end

    it 'finds words across a line break, and takes no offence at characters that no database takes' do
      take_comments(setup, remote_comment('1001_1', text: "How much?\n\nAnd\u00A0which sizes?"),
                    publication: comment_publication(setup, caption: "Winter boots\nare back"))

      ['how much? and which', "How much?\nAnd which", 'boots are', "siz\u0000es"].each do |query|
        expect(ask(query: query)['counts']).to include('all' => 1), query.inspect
      end
      expect(ask(query: "\u0000")['threads'].size).to eq(1)
    end

    it 'has the time of the comment it shows, also when a later one is deleted' do
      take_comments(setup, remote_comment('1001_1'), remote_comment('1001_2', text: 'Which sizes?', at: written_at + 3.days))
      card = -> { ask['threads'].sole.then { |thread| [thread['last_comment']['text'], thread['last_comment_at']] } }
      expect(card.call).to eq(['Which sizes?', '2026-12-05T10:00:00Z'])

      Inclamo::Meta::CommentIntake.new(setup).remove('1001_2', at: Time.current)
      expect(card.call).to eq(['How much?', '2026-12-02T10:00:00Z'])
    end

    it 'goes on after its last row, whatever has moved up meanwhile' do
      people = (1..27).map { |number| ["70#{number}", "Shopper #{number}"] }
      people.each_with_index do |by, index|
        take_comments(setup, remote_comment("1001_#{index}", by: by, text: by.last, at: written_at + (index / 2).minutes))
      end

      first = ask
      expect(texts(first)).to eq(people.last(25).reverse.map(&:last))
      expect(first['counts']['all']).to eq(27)

      take_comments(setup, remote_comment('1001_90', by: people.first, text: 'One more thing', at: written_at + 1.hour))
      second = ask(cursor: first['next'])
      expect(texts(second)).to eq(['Shopper 2'])
      expect(second).to include('next' => nil, 'counts' => a_hash_including('all' => 27))
    end

    it 'refuses a filter and a cursor that are none' do
      ask(filter: 'spam')
      expect(refused('invalid_filter', 422)).to be(true)

      ['x', '2026-13-01T00:00:00.000000Z_1', '2026-12-01T00:00:00.000000Z_1; DROP'].each do |cursor|
        ask(cursor: cursor)
        expect(refused('invalid_cursor', 422)).to be(true), cursor
      end
    end

    it 'is empty where nothing is set up, and asks Meta nothing by itself' do
      setup.destroy!

      expect(ask).to eq('threads' => [], 'counts' => nothing, 'next' => nil, 'sources' => [])
      expect(meta_calls).not_to have_been_made
    end
  end

  describe 'who sees it' do
    let(:stranger) { create(:user, account: account, role: :agent) }

    before { take_comments(setup, remote_comment('1001_1')) }

    it 'is an agent of the inbox and every administrator of the account' do
      [agent, administrator].each { |member| expect(texts(ask(as: member))).to eq(['How much?']) }
    end

    it 'is nobody without it: neither rows nor numbers, and one answer for what is not theirs and what is not there' do
      expect(ask(as: stranger)).to include('threads' => [], 'counts' => a_hash_including('all' => 0), 'sources' => [])

      ask("/#{thread_of('1001_1').id}", as: stranger)
      not_theirs = response.parsed_body
      expect(refused('not_found', 404)).to be(true)
      ['/999999999999', '/nonsense', '/99999999999999999999'].each do |path|
        ask(path)
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body).to eq(not_theirs)
      end
      ask(source: page, as: stranger)
      expect(refused('not_found', 404)).to be(true)
      refresh(source: page, as: stranger)
      expect(refused('not_found', 404)).to be(true)
    end

    it 'keeps two accounts with the same Page apart' do
      other = create(:account)
      other_agent = create(:user, account: other, role: :agent)
      other_setup = set_up_comments(create_page_inbox(other, members: [other_agent]))
      take_comments(other_setup, remote_comment('1001_1', text: 'Theirs'))

      expect(texts(ask)).to eq(['How much?'])
      ask("/#{thread_of('1001_1', in_setup: other_setup).id}")
      expect(refused('not_found', 404)).to be(true)
    end

    it 'is nobody in an account that is not offered comments' do
      offering_comments(accounts: '0') do
        [-> { ask }, -> { ask("/#{thread_of('1001_1').id}") }, -> { refresh }].each do |call|
          call.call
          expect(refused('not_offered', 404)).to be(true)
        end
      end
    end

    it 'is asked for a sign-in' do
      get url
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'a thread' do
    it 'has every comment with what became of it, the oldest first' do
      take_comments(setup, remote_comment('1001_1', permalink: 'https://www.facebook.com/example/posts/1?comment_id=1'),
                    remote_comment('1001_2', by: store, text: '99 EUR', at: written_at + 1.minute, parent_id: '1001_1',
                                             parent_author_id: alice.first),
                    remote_comment('1001_3', text: nil, attachment_type: 'photo', at: written_at + 2.minutes, parent_id: '1001_1',
                                             parent_author_id: alice.first))
      question, own, photo = %w[1001_1 1001_2 1001_3].map { |id| stored_comment(setup, id) }
      question.actions.create!(operation_id: 'a', kind: 'reply', text: '99 EUR', user: agent, state: 'done', external_id: '1001_2')
      waiting = photo.actions.create!(operation_id: 'b', kind: 'reply', text: 'Nice!', user: agent, state: 'unknown')

      thread = ask("/#{question.thread_id}")

      expect(thread).to include('id' => question.thread_id, 'status' => 'needs_reply', 'answer' => { 'allowed' => true, 'problem' => nil })
      expect(thread['comments']).to eq(
        [
          { 'id' => question.id, 'kind' => 'question', 'own' => false, 'author_name' => 'Alice', 'text' => 'How much?', 'attachment_type' => nil,
            'permalink' => 'https://www.facebook.com/example/posts/1?comment_id=1', 'written_at' => '2026-12-02T10:00:00Z', 'state' => 'visible',
            'answered_at' => '2026-12-02T10:01:00Z', 'parent_id' => nil,
            'reply_place' => { 'under_id' => question.id, 'prefix' => nil, 'hidden' => false },
            'sent_by' => nil, 'by_ai' => false, 'pending' => nil },
          { 'id' => own.id, 'kind' => 'store', 'own' => true, 'author_name' => 'Example Boots', 'text' => '99 EUR', 'attachment_type' => nil,
            'permalink' => nil, 'written_at' => '2026-12-02T10:01:00Z', 'state' => 'visible', 'answered_at' => nil, 'parent_id' => question.id,
            'reply_place' => { 'under_id' => own.id, 'prefix' => nil, 'hidden' => false }, 'sent_by' => { 'id' => agent.id, 'name' => 'Oleh' },
            'by_ai' => false, 'pending' => nil },
          { 'id' => photo.id, 'kind' => 'question', 'own' => false, 'author_name' => 'Alice', 'text' => nil, 'attachment_type' => 'photo',
            'permalink' => nil, 'written_at' => '2026-12-02T10:02:00Z', 'state' => 'visible', 'answered_at' => nil, 'parent_id' => question.id,
            'reply_place' => { 'under_id' => photo.id, 'prefix' => nil, 'hidden' => false }, 'sent_by' => nil, 'by_ai' => false,
            'pending' => { 'action_id' => waiting.id, 'kind' => 'reply', 'state' => 'unknown', 'text' => 'Nice!' } }
        ]
      )
    end

    it 'names the Instagram account that answers, and not the Page it is linked to' do
      take_comments(instagram, remote_comment('18001', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    remote_comment('18002', by: MetaCommentStubs::INSTAGRAM_STORE, text: '99 EUR', at: written_at + 1.minute, parent_id: '18001',
                                            parent_author_id: MetaCommentStubs::INSTAGRAM_ALICE.first))

      thread = ask("/#{thread_of('18001', in_setup: instagram).id}")

      expect(thread['account_name']).to eq('example.boots')
      expect(thread['post']['publication']['account_name']).to eq('example.boots')
      expect(thread['comments'].pluck('author_name')).to eq(%w[alice.a example.boots])
      expect(ask['sources'].pluck('name')).to eq(['Example Boots', 'example.boots'])
    end

    it 'says where a reply on Instagram really lands and how it begins there' do
      take_comments(instagram, remote_comment('18001', by: MetaCommentStubs::INSTAGRAM_BOB),
                    remote_comment('18002', by: MetaCommentStubs::INSTAGRAM_ALICE, at: written_at + 1.minute, parent_id: '18001',
                                            parent_author_id: MetaCommentStubs::INSTAGRAM_BOB.first),
                    remote_comment('18003', by: MetaCommentStubs::INSTAGRAM_ALICE, at: written_at + 2.minutes, parent_id: '17000'))
      first_level = stored_comment(instagram, '18001')

      comments = ask("/#{thread_of('18002', in_setup: instagram).id}")['comments']

      expect(comments.pluck('parent_id', 'reply_place'))
        .to eq([[first_level.id, { 'under_id' => first_level.id, 'prefix' => '@alice.a ', 'hidden' => false }],
                [nil, { 'under_id' => nil, 'prefix' => '@alice.a ', 'hidden' => false }]])

      first_level.update!(state: 'hidden')
      comments = ask("/#{thread_of('18002', in_setup: instagram).id}")['comments']
      expect(comments.map { |one| [one['state'], one['reply_place']['hidden']] }).to eq([['visible', true], ['visible', false]])
    end

    it 'never shows a word of a deleted comment, not even as the last one' do
      take_comments(setup, remote_comment('1001_1', permalink: 'https://www.facebook.com/1'),
                    remote_comment('1001_2', text: 'My address', at: written_at + 1.minute))
      kept = thread_of('1001_1')
      # As if something had left the words in the row.
      stored_comment(setup, '1001_2').update!(state: 'deleted')
      expect(ask['threads'].sole['last_comment']).to include('text' => 'How much?', 'state' => 'visible')
      expect(ask(query: 'my address')['threads']).to eq([])

      stored_comment(setup, '1001_1').update!(state: 'deleted')
      expect(ask).to include('threads' => [], 'counts' => nothing)

      thread = ask("/#{kept.id}")
      expect(thread['status']).to eq('none')
      expect(thread['last_comment']).to eq('text' => nil, 'attachment_type' => nil, 'own' => false, 'state' => 'deleted')
      expect(thread['comments'].map { |one| one.values_at('state', 'text', 'permalink') }.uniq).to eq([['deleted', nil, nil]])
      expect(response.body).not_to match(/My address|How much/)
    end

    it 'shows a comment whose author Meta does not name' do
      take_comments(setup, remote_comment('1001_1', by: nil))

      expect(ask['threads'].sole['author']).to eq('name' => nil)
      expect(ask("/#{thread_of('1001_1').id}")['comments'].sole).to include('author_name' => nil, 'text' => 'How much?')
    end

    it 'says that it cannot be answered with the access there is' do
      take_comments(setup, remote_comment('1001_1'))
      stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['pages_manage_engagement'])

      expect(ask("/#{thread_of('1001_1').id}")['answer']).to eq('allowed' => false, 'problem' => 'permission')
    end

    it 'is shown also while Meta does not say whether it can be answered' do
      take_comments(setup, remote_comment('1001_1'))
      stub_grants(answer: meta_error(2), status: 500)

      expect(ask("/#{thread_of('1001_1').id}")).to include('answer' => { 'allowed' => nil, 'problem' => 'unavailable' }, 'status' => 'needs_reply')
      expect(response).to have_http_status(:ok)
    end

    it 'goes on saying that a reply may be out, whatever was refused or done with the comment after it' do
      take_comments(setup, remote_comment('1001_1'))
      comment = stored_comment(setup, '1001_1')
      pending = -> { ask("/#{comment.thread_id}")['comments'].first['pending'] }
      open = comment.actions.create!(operation_id: 'a', kind: 'reply', text: 'Yes', user: agent, state: 'unknown')
      said = { 'action_id' => open.id, 'kind' => 'reply', 'state' => 'unknown', 'text' => 'Yes' }

      [%w[reply refused], %w[hide done], %w[show done], %w[hide unknown]].each_with_index do |(kind, state), index|
        comment.actions.create!(operation_id: "later-#{index}", kind: kind, user: agent, state: state, updated_at: (index + 1).minutes.from_now)
        expect(pending.call).to eq(said), "#{kind} #{state}"
      end

      open.update!(state: 'done')
      expect(pending.call).to include('kind' => 'hide', 'state' => 'unknown')
    end

    it 'forgets a hiding of unknown outcome once Meta was asked for the comments again' do
      take_comments(setup, remote_comment('1001_1'))
      comment = stored_comment(setup, '1001_1')
      comment.actions.create!(operation_id: 'a', kind: 'hide', user: agent, state: 'unknown')
      setup.update!(refreshed_at: 1.minute.ago)
      expect(ask("/#{comment.thread_id}")['comments'].sole['pending']).to include('kind' => 'hide', 'state' => 'unknown', 'text' => nil)

      setup.update!(refreshed_at: 1.minute.from_now)
      expect(ask("/#{comment.thread_id}")['comments'].sole['pending']).to be_nil
    end
  end

  describe 'asking Meta now' do
    before do
      stub_facebook_posts(facebook_post(comments: [facebook_comment('1001_1')]))
      stub_instagram_media(instagram_media(comments: [instagram_comment('18001', text: 'Hi')]))
    end

    it 'brings the new comments of every source of the member' do
      instagram

      given = refresh

      expect(response).to have_http_status(:ok)
      expect(given['sources'].map { |one| [one['network'], one['problem'], one['refreshed_at'].present?] })
        .to eq([['facebook', nil, true], ['instagram', nil, true]])
      expect(texts(ask)).to contain_exactly('How much?', 'Hi')
    end

    it 'asks for one source alone, even right after the last time' do
      instagram
      2.times { refresh(source: page) }

      expect(reads_of("#{MetaStubs::PAGE_ID}/published_posts")).to have_been_made.twice
      expect(reads_of("#{MetaStubs::INSTAGRAM_ID}/media")).not_to have_been_made
    end

    it 'says what stands in the way of one source and goes on with the other' do
      instagram
      stub_meta_error("#{MetaStubs::PAGE_ID}/published_posts", 4)

      expect(refresh['sources'].pluck('problem')).to eq(['rate_limited', nil])
      expect(texts(ask)).to eq(['Hi'])
    end

    it 'does not fail with one source that breaks off' do
      allow(Inclamo::Meta::CommentRefresh).to receive(:call).and_raise(ActiveRecord::ConnectionTimeoutError)

      expect(refresh['sources'].pluck('id', 'refreshed_at', 'problem')).to eq([[page, nil, 'unavailable']])
      expect(response).to have_http_status(:ok)
    end

    # As CommentRefresh has it while somebody is at the source.
    def busy(setup)
      key = "inclamo:meta:comments:#{setup.id}"
      Redis::Alfred.set(key, 'somebody', ex: 60)
      yield
    ensure
      Redis::Alfred.delete(key)
    end

    it 'waits for a look that somebody else has begun, and then looks itself' do
      setup.update!(refreshed_at: 1.minute.ago)
      busy(setup) do
        done = Thread.new { sleep(1) && Redis::Alfred.delete("inclamo:meta:comments:#{setup.id}") }
        expect(refresh['sources'].sole).to include('problem' => nil)
        done.join
      end

      expect(reads_of("#{MetaStubs::PAGE_ID}/published_posts")).to have_been_made.once
      expect(setup.reload.refreshed_at).to be > 30.seconds.ago
    end

    it 'does not pass off an earlier look as this one when it could not look itself' do
      stub_const('Api::V1::Accounts::Inclamo::MetaCommentThreadsController::WAIT_FOR', 0.6)
      instagram
      setup.update!(refreshed_at: 1.minute.ago)

      busy(setup) { expect(refresh['sources'].pluck('network', 'problem')).to eq([%w[facebook unavailable], ['instagram', nil]]) }

      expect(reads_of("#{MetaStubs::PAGE_ID}/published_posts")).not_to have_been_made
      expect(ask['sources'].pluck('problem')).to eq([nil, nil])
    end

    # Outside the examples' transaction, where each source is refreshed with a
    # database connection of its own, as in production.
    describe 'with every connection apart' do
      self.use_transactional_tests = false

      after do
        Inclamo::MetaCommentSource.where(account_id: account.id).delete_all
        InboxMember.where(inbox_id: inbox.id).delete_all
        Inbox.where(id: inbox.id).delete_all
        [WorkingHour, CannedResponse, Label, Channel::FacebookPage, NotificationSetting, AccountUser].each do |model|
          model.where(account_id: account.id).delete_all
        end
        AccessToken.where(owner: agent).delete_all
        Account.where(id: account.id).delete_all
        User.where(id: agent.id).delete_all
      end

      it 'answers how it went this time' do
        instagram
        stub_meta_error("#{MetaStubs::INSTAGRAM_ID}/media", 4)

        expect(refresh['sources'].map { |one| [one['network'], one['problem'], one['refreshed_at'].present?] })
          .to eq([['facebook', nil, true], ['instagram', 'rate_limited', true]])
        expect(texts(ask)).to eq(['How much?'])
      end
    end
  end
end
