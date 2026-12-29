# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_public')

# Public questions and reviews of the account's shops, and the answers to them
# (capability rozetka-questions-and-reviews). Every name and number is made up.
RSpec.describe 'Public questions and reviews of marketplaces', type: :request do
  include_context 'with public texts on Rozetka'

  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent, display_name: 'Mary Example', email: 'mary@example.com') }
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/marketplaces/public-texts" }

  before { create(:inbox_member, inbox: shop.inbox, user: agent) }

  def ask(path = '', user: agent, **params)
    get "#{base}#{path}", params: params, headers: user.create_new_auth_token
    response.parsed_body
  end

  def answer(name = 'item-comment:1', text: 'Yes, it is.', press: 'press-1', seen: nil, user: agent)
    entry = public_entry(name)
    seen ||= seen_of(name)
    post "#{base}/#{entry.id}/answers", params: { text: text, operation_id: press, seen: seen }, headers: user.create_new_auth_token, as: :json
    response.parsed_body
  end

  # A shop with one of each kind, and of what waits and what does not.
  def full_shop
    item_comments.push(
      item_comment(1, 'Is it warm?', now - 3.days),
      item_comment(2, 'And cold?', now - 2.days, children: [comment_under(2, 21, 'No', now - 1.day, shop: true)]),
      item_comment(3, 'Good lamp', now - 5.days, type: 'comment', mark: 5, dignity: 'Bright', shortcomings: 'Heavy'),
      item_comment(4, '', now - 6.hours, type: 'comment', mark: 3),
      item_comment(5, 'Not shown yet', now - 5.hours, status: 'unapproved')
    )
    market_reviews.push(market_review(1, 'All fine', now - 4.days),
                        market_review(2, 'Fine too', now - 4.hours, reply: review_reply(22, 2, 'Thank you', now)),
                        market_review(3, '', now - 3.hours))
    reading
  end

  def names(body)
    ids = body['entries'].pluck('id')
    shop.threads.where(id: ids).index_by(&:id).values_at(*ids).map(&:external_id)
  end

  describe 'the list' do
    before { full_shop }

    it 'shows every kind with what it has, the latest first, and how many wait' do
      body = ask

      expect(names(body)).to eq(%w[market-review:3 market-review:2 item-comment:5 item-comment:4 item-comment:2 item-comment:1 market-review:1
                                   item-comment:3])
      expect(body).to include('waiting' => 3, 'next' => nil)
      expect(body['shops']).to eq([{ 'id' => shop.id, 'name' => shop.name, 'platform' => 'rozetka', 'title' => 'Rozetka', 'inbox_id' => shop.inbox_id,
                                     'status' => 'connected', 'right_missing' => false, 'problems' => [] }])
      expect(body['entries'].last)
        .to include('kind' => 'product_review', 'waits' => true, 'author_name' => 'Pat Example', 'text' => 'Good lamp', 'answer_state' => nil,
                    'details' => { 'mark' => 5, 'advantages' => 'Bright', 'shortcomings' => 'Heavy' },
                    'subject' => { 'id' => '501', 'title' => 'Лампа "Приклад"', 'url' => 'https://rozetka.com.ua/ua/501/p501/' })
      expect(body['entries'].second).to include('kind' => 'shop_review', 'waits' => false, 'subject' => nil, 'answer_state' => 'published')
    end

    it 'shows what waits, the longest first, and one kind or one shop alone' do
      expect(names(ask(waiting: true))).to eq(%w[item-comment:3 market-review:1 item-comment:1])
      expect(names(ask(kind: 'question'))).to eq(%w[item-comment:5 item-comment:2 item-comment:1])
      expect(ask(kind: 'product_review')).to include('waiting' => 1, 'entries' => have_attributes(size: 2))
      expect(names(ask(kind: 'shop_review', waiting: true))).to eq(%w[market-review:1])
      expect(ask(shop: shop.id)['entries'].size).to eq(8)
    end

    # The rows are there, and what belongs to them comes with the next queries.
    def between_the_queries
      came = false
      allow(ActiveRecord::Associations::Preloader).to receive(:new).and_wrap_original do |original, **loading|
        (came = true) && yield if !came && loading[:records].first.is_a?(Inclamo::MarketplaceThread)
        original.call(**loading)
      end
    end

    it 'goes without the texts of a shop whose inbox is being deleted in that moment' do
      between_the_queries { Inclamo::MarketplaceConnection.where(id: shop.id).delete_all }

      expect(ask('', user: admin)).to include('entries' => [], 'waiting' => 0)
    end

    it 'knows nothing of an entry whose shop is being deleted in that moment' do
      id = public_entry('item-comment:1').id
      between_the_queries { Inclamo::MarketplaceConnection.where(id: shop.id).delete_all }

      ask("/#{id}", user: admin)

      expect(response).to have_http_status(:not_found)
    end

    it 'goes without a text that is being erased in that moment' do
      entry = public_entry('item-comment:1')
      between_the_queries { entry.public_texts.update_all(erased_at: now, author_name: nil, text: nil, details: {}) }

      expect(names(ask)).to contain_exactly(*%w[market-review:3 market-review:2 market-review:1 item-comment:5 item-comment:4 item-comment:3 item-comment:2])
    end

    it 'refuses a kind, a place or a shop there is not' do
      { { kind: 'chat' } => 422, { cursor: 'nowhere' } => 422, { cursor: '2026-99-28T10:00:00.000000Z_1' } => 422, { shop: 0 } => 404 }
        .each do |asked, status|
          body = ask(**asked)
          expect([response.status, body['message'].present?]).to eq([status, true]), asked.to_s
        end
    end

    it 'has no email, phone, order or number of an author in an answer to the browser, nor in a table' do
      answers = [ask, *public_entries_shown].join
      texts = Inclamo::MarketplacePublicText.where(thread_id: shop.threads.select(:id))
      rows = [shop.threads.reload, texts].flat_map { |all| all.map(&:attributes) }.to_s

      RozetkaPublic::NOT_KEPT.each { |private_one| expect(answers + rows).not_to include(private_one) }
    end

    def public_entries_shown
      shop.threads.public_entries.ids.map { |id| ask("/#{id}") }
    end
  end

  it 'gives the list twenty-five at a time, and asks the database as often for one entry as for all' do
    30.times { |n| market_reviews << market_review(n + 1, "Review #{n + 1}", now - n.minutes) }
    item_comments << item_comment(1, 'Is it warm?', now - 1.day)
    2.times { reading && travel(15.minutes) }
    count = lambda do |**asked|
      queries = 0
      ActiveSupport::Notifications.subscribed(->(*) { queries += 1 }, 'sql.active_record') { ask(**asked) }
      queries
    end
    count.call

    expect(count.call(kind: 'question')).to eq(count.call(kind: 'shop_review'))

    first = ask
    second = ask(cursor: first['next'])
    expect([first['entries'].size, second['entries'].size, second['next']]).to eq([25, 6, nil])
    expect(names(first) & names(second)).to be_empty
    waiting = ask(waiting: true)
    rest = ask(waiting: true, cursor: waiting['next'])
    expect(names(waiting) + names(rest)).to eq((names(first) + names(second)).reverse)
  end

  describe 'who sees what' do
    let(:other_agent) { create(:user, account: account, role: :agent) }
    let(:entry) { public_entry('item-comment:1') }

    before do
      item_comments << item_comment(1, 'Is it warm?', now)
      reading
    end

    it 'shows an administrator every shop, an agent those of his inboxes, and nobody else anything' do
      expect(names(ask(user: admin))).to eq(['item-comment:1'])
      expect(ask("/#{entry.id}", user: admin)).to include('text' => 'Is it warm?')

      expect(ask(user: other_agent)).to include('entries' => [], 'shops' => [], 'waiting' => 0)
      ask("/#{entry.id}", user: other_agent)
      hidden = [response.status, response.body]
      ask('/0', user: other_agent)
      expect([response.status, response.body]).to eq(hidden).and(eq([404, hidden.last]))

      post "#{base}/#{entry.id}/answers", params: { text: 'Yes', operation_id: 'x' }, headers: other_agent.create_new_auth_token, as: :json
      expect([response.status, response.body]).to eq(hidden)
      expect(public_answers).to be_empty
    end

    it 'does not show a member of another account a shop of this one' do
      outsider = create(:user, account: create(:account), role: :administrator)
      get base, headers: outsider.create_new_auth_token
      expect(response).to have_http_status(:unauthorized)

      get "/api/v1/accounts/#{outsider.accounts.first.id}/inclamo/marketplaces/public-texts/#{entry.id}", headers: outsider.create_new_auth_token
      expect(response).to have_http_status(:not_found)
    end

    it 'keeps the texts of a disconnected shop to be read, without an answer' do
      shop.disconnect!

      expect(ask['shops'].sole).to include('status' => 'disconnected', 'right_missing' => false, 'problems' => [])
      expect(ask("/#{entry.id}")).to include('text' => 'Is it warm?', 'answer' => { 'allowed' => false, 'problem' => 'not_connected' })
      expect(answer).to include('error' => 'not_connected')
      expect(response).to have_http_status(:conflict)
    end

    it 'knows of nothing where the operator has not switched public texts on, and the menu neither' do
      status = lambda do
        get "/api/v1/accounts/#{account.id}/inclamo/status", headers: agent.create_new_auth_token
        response.parsed_body['marketplace_public_texts']
      end
      expect(status.call).to be(true)

      with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: '') do
        ask
        expect(response).to have_http_status(:not_found)
        ask("/#{entry.id}")
        expect(response).to have_http_status(:not_found)
        answer
        expect(response).to have_http_status(:not_found)
        expect(status.call).to be(false)
      end
      expect(public_answers).to be_empty
    end

    it 'tells an agent of another inbox that there is no page for them' do
      get "/api/v1/accounts/#{account.id}/inclamo/status", headers: other_agent.create_new_auth_token

      expect(response.parsed_body['marketplace_public_texts']).to be(false)
    end

    it 'names the shop whose key may not read them' do
      shop.feeds.find_by!(key: 'reviews').update!(problem: 'right_missing')

      expect(ask['shops'].sole).to include('right_missing' => true, 'status' => 'connected',
                                           'problems' => [{ 'problem' => 'right_missing', 'problem_at' => nil, 'lists' => ['reviews'] }])
    end

    it 'names both where its lists do not come for different reasons, the worst first' do
      shop.feeds.find_by!(key: 'questions').update!(problem: 'no_answer', problem_at: now - 1.day)
      shop.feeds.find_by!(key: 'reviews').update!(problem: 'right_missing', problem_at: now - 1.hour)

      expect(ask['shops'].sole)
        .to include('right_missing' => true,
                    'problems' => [{ 'problem' => 'right_missing', 'problem_at' => (now - 1.hour).iso8601, 'lists' => ['reviews'] },
                                   { 'problem' => 'no_answer', 'problem_at' => (now - 1.day).iso8601, 'lists' => ['questions'] }])
    end

    it 'says since when both of its lists do not come, where one failed earlier' do
      shop.feeds.find_by!(key: 'questions').update!(problem: 'no_answer', problem_at: now - 1.day)
      shop.feeds.find_by!(key: 'reviews').update!(problem: 'no_answer', problem_at: now - 1.hour)

      expect(ask['shops'].sole).to include('problems' => [{ 'problem' => 'no_answer', 'problem_at' => (now - 1.hour).iso8601,
                                                            'lists' => match_array(%w[questions reviews]) }])
    end

    it 'names the shop whose questions and reviews do not come, since when, and which of them' do
      [RozetkaPublic::QUESTIONS, RozetkaPublic::REVIEWS].each do |address|
        stub_request(:get, address).with(query: hash_including({})).to_return(status: 500)
      end
      travel(15.minutes)
      since = Time.current.iso8601
      reading
      travel(15.minutes)
      reading

      expect(shop.reload).to have_attributes(status: 'connected', problem: nil)
      expect(ask['shops'].sole).to include('status' => 'connected', 'right_missing' => false,
                                           'problems' => [{ 'problem' => 'no_answer', 'problem_at' => since,
                                                            'lists' => match_array(%w[questions reviews]) }])

      stub_rozetka_public
      stub_request(:get, RozetkaPublic::REVIEWS).with(query: hash_including({})).to_return(status: 500)
      travel(15.minutes)
      reading
      expect(ask['shops'].sole).to include('problems' => [{ 'problem' => 'no_answer', 'problem_at' => since, 'lists' => ['reviews'] }])
    end

    it 'says nothing here of what is wrong with the chats' do
      shop.feeds.find_by!(key: 'orders').update!(problem: 'no_answer', problem_at: now)
      shop.note_troubles!

      expect(shop.reload.problem).to eq('no_answer')
      expect(ask['shops'].sole).to include('right_missing' => false, 'problems' => [])
    end

    it 'tells a shop that is connected twice from one whose key is refused' do
      shop.feeds.find_by!(key: 'reviews').update!(problem: 'no_answer', problem_at: now - 1.day)
      shop.refuse!('connected_elsewhere')

      expect(ask['shops'].sole).to include('status' => 'refused',
                                           'problems' => [{ 'problem' => 'connected_elsewhere', 'problem_at' => now.iso8601, 'lists' => [] }])
    end
  end

  describe 'one entry' do
    before { full_shop }

    def problem(name)
      ask("/#{public_entry(name).id}")['answer']
    end

    it 'has its texts in their order, and who of the team wrote which' do
      answer(text: 'Yes, it is.')
      item_comments.first[:children].push(comment_under(1, 12, 'Thank you', now + 5.minutes))
      travel(15.minutes)
      reading

      body = ask("/#{public_entry('item-comment:1').id}")
      expect(body['texts'].map { |text| text.values_at('author', 'author_name', 'here', 'text', 'state') })
        .to eq([['buyer', 'Pat Example', false, 'Is it warm?', 'published'], ['shop', 'Mary Example', true, 'Yes, it is.', 'in_review'],
                ['buyer', 'Pat Example', false, 'Thank you', 'published']])
      expect(body).to include('waits' => true, 'answer' => { 'allowed' => true, 'problem' => nil })
    end

    it 'says why it cannot be answered' do
      expect(%w[item-comment:1 item-comment:2 market-review:1].map { |name| problem(name)['allowed'] }).to eq([true, true, true])
      expect(%w[item-comment:4 item-comment:5 market-review:2 market-review:3].map { |name| problem(name) })
        .to eq(%w[no_text unpublished answered no_text].map { |why| { 'allowed' => false, 'problem' => why } })
    end
  end

  describe 'an answer' do
    before do
      item_comments << item_comment(1, 'Is it warm?', now - 1.hour)
      market_reviews << market_review(1, 'All fine', now - 1.hour)
      reading
      public_searches.clear
    end

    it 'leaves once, under its question, and is shown in review with who gave it' do
      body = answer

      expect(response).to have_http_status(:created)
      expect(public_answers)
        .to eq([['/item-comments/create-comment', { 'parent_id' => 1, 'text' => 'Yes, it is.', 'item_id' => 501, 'is_reade' => 1 }]])
      expect(body['entry']).to include('waits' => false, 'answer_state' => 'in_review')
      expect(body['entry']['texts'].last).to include('text' => 'Yes, it is.', 'author_name' => 'Mary Example', 'state' => 'in_review')
      expect(account.conversations.count).to eq(0)
    end

    it 'is one however often the same press arrives' do
      2.times { answer }

      expect(response).to have_http_status(:created)
      expect(public_answers.size).to eq(1)
      expect(public_entry('item-comment:1').public_texts.count).to eq(2)
    end

    it 'waits until the person has seen what was written since, also in the cabinet' do
      item_comments.first[:children] << comment_under(1, 11, 'It is', now, shop: true)
      body = answer

      expect(response).to have_http_status(:conflict)
      expect(body).to include('error' => 'changed', 'message' => /This has changed since you opened it/)
      expect(body['entry']['texts'].pluck('text')).to eq(['Is it warm?', 'It is'])
      expect(public_answers).to be_empty

      answer(seen: body['entry']['seen'], press: 'press-2')
      expect(response).to have_http_status(:created)
      expect(public_answers.size).to eq(1)
    end

    # After these an answer that is not in Rozetka's list is not coming.
    def seventy_six_minutes_of_looks
      while (at = public_entry('item-comment:1').public_texts.minimum(:check_at)) && at <= now + 76.minutes
        travel_to(at)
        Inclamo::Marketplaces::PublicChecks.call(public_entry('item-comment:1').id)
      end
    end

    describe 'when what the person was shown stands otherwise by now' do
      # Presses with what the page showed before Rozetka's side became another.
      def press_after
        seen = seen_of('item-comment:1')
        yield
        given = public_answers.size
        body = answer(seen: seen, press: 'press-2')
        expect([response.status, body['error'], public_answers.size]).to eq([409, 'changed', given])
        body['entry']['texts'].map { |text| text.values_at('text', 'state') }
      end

      it 'shows first that an answer called lost has arrived after all' do
        stub_request(:post, RozetkaPublic::ANSWER).to_raise(Errno::ECONNRESET)
        answer
        seventy_six_minutes_of_looks
        expect(texts_of('item-comment:1').last).to eq(['shop', 'Yes, it is.', 'refused'])
        stub_rozetka_public

        shown = press_after { item_comments.first[:children] << comment_under(1, 11, 'Yes, it is.', now, shop: true) }

        expect(shown).to eq([['Is it warm?', 'published'], ['Yes, it is.', 'published']])
        expect(item_comments.first[:children].size).to eq(1)
      end

      it 'shows first that a blocked answer was let through after all' do
        answer
        item_comments.first[:children].first[:status] = 'locked'
        travel(15.minutes)
        reading
        expect(texts_of('item-comment:1').last).to eq(['shop', 'Yes, it is.', 'blocked'])

        shown = press_after { item_comments.first[:children].first[:status] = 'active' }

        expect(shown.last).to eq(['Yes, it is.', 'published'])
      end

      it 'shows first that the question has other words' do
        expect(press_after { item_comments.first[:text] = 'Is it cold?' }).to eq([['Is it cold?', 'published']])
      end

      it 'shows first that a review has another mark or names other shortcomings' do
        item_comments.replace([item_comment(1, 'Good lamp', now - 1.hour, type: 'comment', mark: 5)])
        reading

        press_after { item_comments.first.merge!(mark: 1, shortcomings: 'It broke') }

        expect(response.parsed_body['entry']['details']).to eq('mark' => 1, 'shortcomings' => 'It broke')
      end
    end

    it 'is not taken without the name of its press' do
      expect(answer(press: '')).to include('error' => 'invalid_operation')
      expect(answer(press: 'a b')).to include('error' => 'invalid_operation')
      expect(public_answers).to be_empty
    end

    it 'says which rule a text breaks, and Rozetka is not even asked' do
      { '' => 'text_empty', '  ' => 'text_empty', 'a' * 2001 => 'text_too_long', 'Hello {{ contact.name }}' => 'text_variables',
        'Write to shop@example.com' => 'text_email', 'Call +15005550123' => 'text_phone', 'Телефон 067 123 45 67' => 'text_phone',
        'See https://example.com/lamp' => 'text_link', 'See магазин.укр' => 'text_link', 'See example.com.ua' => 'text_link',
        'Your order #100045 is ready' => 'text_order' }.each do |text, code|
        expect(answer(text: text)).to include('error' => code), text
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(response.parsed_body['message']).to eq('The answer has an order number, and everybody would see it. Remove it.')
      expect(answer(text: 'See https://example.com/lamp')['message']).to include('"https://example.com/lamp"')
      expect(public_searches).to be_empty
      expect(public_entry('item-comment:1').public_texts.count).to eq(1)
    end

    it 'may have a price, a size, a date and a time' do
      ['Ціна 1 299 грн, розмір 40х60 см', 'It costs 12 500 UAH and weighs 2.5 kg',
       'Доставка 28.12.2026 о 14:30, гарантія 24 місяці'].each_with_index do |text, n|
        answer(text: text, press: "press-#{n}")
        expect(response).to have_http_status(:created), text
      end
      expect(public_answers.size).to eq(3)
    end

    it 'answers a review of the shop once: a blocked answer is changed in the cabinet' do
      answer('market-review:1', text: 'Thank you')
      expect(response).to have_http_status(:created)
      expect(answer('market-review:1', text: 'And again', press: 'press-2')).to include('error' => 'answered')
      market_reviews.first[:reply][:status] = 3
      # The person is shown the block first, and then where to go with it.
      expect(answer('market-review:1', text: 'And again', press: 'press-3')).to include('error' => 'changed')

      expect(answer('market-review:1', text: 'And again', press: 'press-4')).to include('error' => 'cabinet')

      expect(response).to have_http_status(:conflict)
      expect(ask("/#{public_entry('market-review:1').id}")).to include('waits' => true, 'answer' => { 'allowed' => false, 'problem' => 'cabinet' })
      expect(public_answers.size).to eq(1)
    end

    it 'is refused for a text that is no longer on Rozetka' do
      item_comments.clear

      expect(answer).to include('error' => 'gone', 'message' => 'This text is no longer on Rozetka. Nothing was published.')
      expect(response).to have_http_status(:conflict)
    end

    it "passes on Rozetka's refusal in the account's language, keeps no trace of it on the page, and lets the person try again" do
      account.update!(locale: 'uk')
      stub_request(:post, RozetkaPublic::ANSWER).to_return(rozetka_failure(1005, description: 'Заборонене слово'))

      expect(answer).to include('error' => 'refused', 'message' => 'Rozetka не прийняла відповідь: Заборонене слово')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(ask("/#{public_entry('item-comment:1').id}")).to include('waits' => true, 'texts' => have_attributes(size: 1), 'answer_state' => nil)

      stub_rozetka_public
      answer(text: 'Another word', press: 'press-2')
      expect(response).to have_http_status(:created)
    end

    it 'is refused again, and not taken for given, when its refusal was lost and the same press comes once more' do
      stub_request(:post, RozetkaPublic::ANSWER).to_return(rozetka_failure(1005, description: 'Forbidden word'))
      first = answer
      expect([response.status, first['error']]).to eq([422, 'refused'])

      expect(answer).to eq(first)
      expect(response).to have_http_status(:unprocessable_entity)

      # And once Rozetka takes it, that press gives it.
      stub_rozetka_public
      answer
      expect(response).to have_http_status(:created)
      expect(public_answers.size).to eq(1)
      expect(texts_of('item-comment:1').last).to eq(['shop', 'Yes, it is.', 'in_review'])
    end

    it 'gives a new answer for the same press once the first is known not to be there, and still knows both' do
      stub_request(:post, RozetkaPublic::ANSWER).to_raise(Errno::ECONNRESET)
      answer
      seventy_six_minutes_of_looks
      stub_rozetka_public

      answer

      expect(response).to have_http_status(:created)
      expect(public_answers.size).to eq(1)
      expect(response.parsed_body['entry']['texts'].map { |text| text.values_at('text', 'state', 'here') })
        .to eq([['Is it warm?', 'published', false], ['Yes, it is.', 'refused', true], ['Yes, it is.', 'in_review', true]])
    end

    it 'is shown as blocked, without a reason of our own, where Rozetka blocks it at once' do
      stub_request(:post, RozetkaPublic::ANSWER).to_return do |request|
        rozetka_success(comment: take_comment(JSON.parse(request.body)).merge(status: 'locked_by_word'))
      end

      body = answer

      expect(response).to have_http_status(:created)
      expect(body['entry']).to include('waits' => true, 'answer' => { 'allowed' => true, 'problem' => nil })
      expect(body['entry']['texts'].last).to include('state' => 'blocked', 'reason' => nil)
    end

    it 'names what else kept it here' do
      { no_right: ['no_right', 422], throttled: ['slow_down', 502], broken: ['no_answer', 502] }.each_with_index do |(how, told), n|
        stub_request(:get, RozetkaPublic::QUESTIONS).with(query: hash_including({})).to_return(rozetka_answer(how))
        forget_marketplace_calls

        expect([answer(press: "press-#{n}")['error'], response.status]).to eq(told)
      end
      expect(public_answers).to be_empty
      expect(public_entry('item-comment:1').public_texts.count).to eq(1)
    end

    it 'does not say of Rozetka, which was not asked, that it wants less of us' do
      seen = seen_of('item-comment:1')
      allow(Inclamo::Marketplaces::Adapters::Rozetka).to receive(:requests_per_minute).and_return(0)

      expect(answer(seen: seen))
        .to include('error' => 'over_budget',
                    'message' => 'The helpdesk has used up its requests to Rozetka for this minute. Nothing was published. Try again in a minute.')
      expect(response).to have_http_status(:bad_gateway)
      expect([public_searches, public_answers]).to all(be_empty)
      account.update!(locale: 'uk')
      expect(answer(seen: seen)['message']).to start_with('Хелпдеск вичерпав свої запити до Rozetka на цю хвилину.')
    end

    it 'leaves no doubt about one whose shop was stopped before it left' do
      allow(Inclamo::Marketplaces::PublicChecks).to receive(:next_look_at).and_wrap_original do |look, *looks|
        Inclamo::MarketplaceConnection.find(shop.id).refuse!
        look.call(*looks)
      end

      body = answer

      expect(response).to have_http_status(:conflict)
      expect(body).to include('error' => 'not_connected')
      expect(body['entry']).to include('waits' => true, 'answer_state' => nil, 'texts' => have_attributes(size: 1))
      expect(public_answers).to be_empty
    end

    it 'says that nobody knows of one Rozetka did not confirm, and sends no other until that is known' do
      stub_request(:post, RozetkaPublic::ANSWER).to_return do |request|
        take_comment(JSON.parse(request.body))
        raise Errno::ECONNRESET
      end
      body = answer
      expect(response).to have_http_status(:created)
      expect(body['entry']).to include('waits' => false, 'answer' => { 'allowed' => false, 'problem' => 'unconfirmed' })
      expect(body['entry']['texts'].last).to include('state' => 'unknown')

      answer
      expect(answer(press: 'press-2')).to include('error' => 'changed')

      expect(a_request(:post, RozetkaPublic::ANSWER)).to have_been_made.once
      expect(ask("/#{public_entry('item-comment:1').id}")['texts'].last).to include('state' => 'in_review', 'here' => true)
    end

    it 'keeps its words out of the log of requests' do
      told = []
      allow(Rails.logger).to receive(:warn) { |line| told << line }
      logged = []
      ActiveSupport::Notifications.subscribed(->(event) { logged << event.payload[:params] }, 'start_processing.action_controller') { answer }

      expect(logged.sole).to include('text' => '[FILTERED]', 'operation_id' => 'press-1')
      expect((logged + told).to_s).not_to include('Yes, it is.')
    end
  end
end
