# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/prom_history')

# One key of a shop opens Prom and Bigl. Each site is read by itself, into the
# shop's one inbox, and the trouble of one is not the other's. Every number, name
# and key is made up.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a shop on Prom'

  let(:room) { '11_500_buyer' }
  let(:down) { { status: 500, body: '' } }
  let(:not_there) { { status: 400, body: { error: 'project is not available' }.to_json } }

  def on_bigl(id, at, **more)
    prom_message(id, at, project: 'biglua', user_name: 'Sam Example', user_phone: '+15005550102', **more)
  end

  def feed(site)
    shop.feeds.find_by!(key: site)
  end

  # How each site is read, as the settings page is told.
  def states
    %w[prom bigl].map { |site| feed(site).state }
  end

  def wait_of(site)
    feed(site).next_poll_at - Time.current
  end

  describe 'dialogs of both sites' do
    before do
      prom_messages.push(prom_message(1, 9.seconds.ago), on_bigl(2, 5.seconds.ago), on_bigl(3, 4.seconds.ago, room_ident: '12_500_buyer'))
      poll
      prom_asked.clear
    end

    it 'come into one inbox, each with its site, and apart also under one name' do
      expect(shop.threads.pluck(:site, :external_id)).to contain_exactly(['prom', room], ['bigl', room], %w[bigl 12_500_buyer])
      expect(texts).to eq(['Text 1'])
      expect(texts(site: 'bigl')).to eq(['Text 2'])
      expect(Conversation.where(id: shop.threads.select(:conversation_id)).pluck(:inbox_id)).to eq([shop.inbox_id] * 3)
      expect(shop.reload.problem).to be_nil
    end

    it 'have contacts of their own: nothing says that one number is one person' do
      people = [dialog, dialog(site: 'bigl')].map { |thread| thread.conversation.contact }

      expect(people.map(&:name)).to eq(['Pat Example', 'Sam Example'])
      expect(people.map { |person| person.custom_attributes['marketplace_phone'] }).to eq(%w[+15005550101 +15005550102])
      expect(shop.threads.where(external_id: room).pluck(:buyer_id)).to contain_exactly('11', 'bigl:11')
    end

    it 'go on in their own conversation, and every request says which site it means' do
      prom_messages.push(on_bigl(4, 10.seconds.from_now), prom_message(5, 11.seconds.from_now))
      # A message that is tried again has the dialog itself asked for.
      dialog(site: 'bigl').message_keys.create!(kind: 'received', external_id: '99', attempts: 1)

      poll_again

      expect(texts).to eq(['Text 1', 'Text 5'])
      expect(texts(site: 'bigl')).to eq(['Text 2', 'Text 4'])
      expect(prom_asked.pluck('project').tally.keys).to contain_exactly('promua', 'biglua')
      expect(prom_asked.select { |query| query.key?('room_ident') }.pluck('project').uniq).to eq(['biglua'])
    end
  end

  describe 'Bigl that stops answering' do
    before do
      prom_messages.push(prom_message(1, 9.seconds.ago), on_bigl(2, 5.seconds.ago))
      poll
      prom_asked.clear
      prom_refusals['biglua'] = down
    end

    it 'is named as the site in trouble, and Prom goes on' do
      prom_messages.push(prom_message(3, 10.seconds.from_now), on_bigl(4, 10.seconds.from_now))
      poll_again
      since = Time.current
      expect(texts).to eq(['Text 1', 'Text 3'])
      expect(texts(site: 'bigl')).to eq(['Text 2'])
      expect(shop.reload).to have_attributes(status: 'connected', problem: 'no_answer', problem_site: 'bigl')
      expect(states).to eq(%w[working no_answer])

      2.times { poll_again }
      expect(feed('bigl')).to have_attributes(problem_at: since, failures: 3)
      expect(wait_of('bigl')).to be_between(400, 480)
      expect(feed('prom')).to have_attributes(problem_at: nil, failures: 0)

      prom_refusals.clear
      2.times { poll_again }
      expect(texts(site: 'bigl')).to eq(['Text 2', 'Text 4'])
      expect(shop.reload).to have_attributes(problem: nil, problem_site: nil)
      expect(states).to eq(%w[working working])
      expect(feed('bigl').problem_at).to be_nil
    end

    it 'is asked for one of the dialogs that wait, no more of them, and they are read once it answers' do
      prom_messages << on_bigl(3, 4.seconds.ago, room_ident: '12_500_buyer')
      prom_refusals.clear
      poll_again
      shop.threads.where(site: 'bigl').update_all(seen_marker: '5')
      prom_messages.push(on_bigl(4, 1.second.ago), on_bigl(5, 1.second.ago, room_ident: '12_500_buyer'))
      prom_refusals['biglua'] = down
      prom_asked.clear

      3.times { poll_again }
      expect(calls).to eq(3)
      expect(shop.threads.where(site: 'bigl')).to all(have_attributes(waiting?: true, failures: 0))
      # Nor that one while its list is not due.
      travel(30.seconds)
      described_class.call(shop.id, [feed('prom').id], Time.current)
      expect(calls).to eq(3)

      prom_refusals.clear
      poll_again
      expect(texts(site: 'bigl')).to eq(['Text 2', 'Text 4'])
      expect(texts('12_500_buyer', site: 'bigl')).to eq(['Text 3', 'Text 5'])
      expect(shop.threads.waiting).to be_empty
    end

    it 'has the dialogs that wait read where it gives them and only its list fails' do
      prom_refusals.clear
      prom_refuses { |query| down if query['project'] == 'biglua' && !query.key?('room_ident') }
      shop.threads.where(site: 'bigl').update_all(seen_marker: '4')
      prom_messages << on_bigl(4, 1.second.ago)

      poll_again

      expect(texts(site: 'bigl')).to eq(['Text 2', 'Text 4'])
      expect(states).to eq(%w[working no_answer])
    end

    it 'is named by nobody where both do not answer' do
      prom_refusals['promua'] = down

      poll_again

      expect(shop.reload).to have_attributes(problem: 'no_answer', problem_site: nil)
      expect(states).to eq(%w[no_answer no_answer])
    end
  end

  # Two messages to a page.
  describe 'a list whose second page does not come' do
    before do
      poll
      stub_const('Inclamo::Marketplaces::Adapters::Prom::MESSAGES', 2)
      (1..3).each { |n| prom_messages << on_bigl(n, (n * 5).seconds.from_now, room_ident: "1#{n}_500_buyer") }
      prom_asked.clear
    end

    def filed
      (1..3).select { |n| texts("1#{n}_500_buyer", site: 'bigl') == ["Text #{n}"] }
    end

    it 'has the dialogs of the first one filed at once, and the others with the next list' do
      prom_refuses { |query| down if query['project'] == 'biglua' && prom_asked.count { |one| one['project'] == 'biglua' } == 2 }

      poll_again
      expect(filed).to eq([1, 2])

      poll_again
      expect(filed).to eq([1, 2, 3])
      expect(states).to eq(%w[working working])
    end

    it 'has them filed also while it goes on failing, and the later ones once it comes' do
      prom_refuses { |query| down if query['project'] == 'biglua' && prom_page(query).any? { |message| message[:id] == 3 } }

      poll_again
      expect(filed).to eq([1, 2])
      5.times { poll_again }
      expect(filed).to eq([1, 2])
      expect(shop.reload).to have_attributes(problem: 'no_answer', problem_site: 'bigl')

      prom_refuses
      poll_again
      expect(filed).to eq([1, 2, 3])
      expect(shop.threads.waiting).to be_empty
    end
  end

  describe 'a site that asks to slow down' do
    before do
      prom_messages.push(prom_message(1, 9.seconds.ago), on_bigl(2, 5.seconds.ago), prom_message(5, 5.seconds.ago, room_ident: '12_500_buyer'))
      poll
      prom_asked.clear
    end

    let(:slow) { { status: 429, headers: { 'Retry-After' => '300' }, body: '' } }

    it 'gets no more requests, and what the other one has just brought is filed' do
      prom_refusals['biglua'] = slow
      prom_messages << prom_message(3, 10.seconds.from_now)

      poll_again

      expect(texts).to eq(['Text 1', 'Text 3'])
      expect(prom_asked.size).to eq(2)
      expect(%w[prom bigl].map { |site| wait_of(site) }).to all(be_between(300, 330))
      expect(shop.reload).to have_attributes(status: 'connected', problem: nil)
    end

    it 'is not asked for a file either, also where it names no time: that message waits' do
      prom_refusals['biglua'] = { status: 429, body: '' }
      file = { attachment_url: 'https://images.example/lamp.png', attachment_name: 'lamp.png', attachment_mime_type: 'image/png' }
      prom_messages << prom_message(4, 10.seconds.from_now, room_ident: '12_500_buyer', type: 'attachment', body: nil, attachments: [file])

      poll_again

      expect(dialog('12_500_buyer')).to have_attributes(waiting?: true, failures: 0)
      expect(texts('12_500_buyer')).to eq(['Text 5'])
    end

    it 'does not have the lists after it asked for' do
      prom_refusals['promua'] = slow

      poll_again

      expect(prom_asked.pluck('project')).to eq(['promua'])
    end

    it 'is as when the calls of the minute are used up' do
      allow(Inclamo::Marketplaces::Adapters::Prom).to receive(:requests_per_minute).and_return(2)
      prom_messages << prom_message(3, 1.minute.from_now)
      travel_to(1.minute.from_now.beginning_of_minute + 5.seconds)

      poll

      expect(prom_asked.size).to eq(1)
      expect(texts).to eq(['Text 1', 'Text 3'])
    end
  end

  describe 'Bigl that was never given' do
    # How long until Prom is asked for it again: a refusal is not over soon.
    { 400 => 810..900, 401 => 810..900, 403 => 810..900, 404 => 810..900, 500 => 108..120, 503 => 108..120 }.each do |status, wait|
      it "is no trouble of the shop, whatever Prom says of it: #{status}" do
        prom_refusals['biglua'] = { status: status, body: { error: 'no' }.to_json }
        prom_messages << prom_message(1, 5.seconds.ago)

        poll

        expect(texts).to eq(['Text 1'])
        expect(shop.reload).to have_attributes(status: 'connected', problem: nil, problem_at: nil, problem_site: nil)
        expect(states).to eq(%w[working not_given])
        expect(wait_of('bigl')).to be_between(wait.begin, wait.end)
      end
    end

    it 'is one that does not answer where the shop has dialogs of it from before it was disconnected' do
      prom_messages << on_bigl(1, 5.seconds.ago)
      poll
      shop.reload.disconnect!
      prom_refusals['biglua'] = { status: 503, body: '' }
      stub_prom_check
      travel(1.minute)

      gone = Inclamo::MarketplaceConnection.find(shop.id)
      Inclamo::Marketplaces::ReplaceCredentials.call(connection: gone, credentials: { 'token' => 'another-key' })
      poll

      expect(states).to eq(%w[working no_answer])
      expect(shop.reload).to have_attributes(problem: 'no_answer', problem_site: 'bigl')
      expect(wait_of('bigl')).to be_between(108, 120)
    end

    it 'begins with what was written since the connection once it is given, and is in trouble like any other from then on' do
      prom_refusals['biglua'] = not_there
      poll
      prom_messages.push(on_bigl(1, 25.hours.ago), on_bigl(2, 2.hours.ago, room_ident: '12_500_buyer'))
      poll_again
      expect(states).to eq(%w[working not_given])

      prom_refusals.clear
      poll_again
      expect(texts('12_500_buyer', site: 'bigl')).to eq(['Text 2'])
      expect(dialog(site: 'bigl')&.conversation_id).to be_nil
      expect(states).to eq(%w[working working])

      prom_refusals['biglua'] = not_there
      poll_again
      expect(shop.reload).to have_attributes(problem: 'no_answer', problem_site: 'bigl')
    end

    it 'is not named where the key may not read chats, which both sites need' do
      %w[promua biglua].each { |project| prom_refusals[project] = { status: 403, body: { error: 'no' }.to_json } }

      poll

      expect(shop.reload).to have_attributes(status: 'connected', problem: 'right_missing')
      expect(states).to eq(%w[right_missing not_given])
    end
  end

  # Nobody has written down what Prom says where a shop is not on Bigl.
  describe 'a key that Bigl alone refuses' do
    let(:bigl_alone) { [feed('bigl').id] }

    before do
      prom_messages << on_bigl(1, 5.seconds.ago)
      poll
      prom_refusals['biglua'] = { status: 401, body: '' }
    end

    it 'does not stop a shop whose Prom has just taken it' do
      prom_messages << prom_message(2, 10.seconds.from_now)

      poll_again

      expect(texts).to eq(['Text 2'])
      expect(shop.reload).to have_attributes(status: 'connected', problem: 'no_answer', problem_site: 'bigl')
      expect(a_request(:get, PromHistory::ROOMS_URL).with(query: hash_including({}))).not_to have_been_made
    end

    it 'is checked where only Bigl was asked: with Prom taking it the shop goes on' do
      check = stub_prom_check
      travel(1.minute)

      described_class.call(shop.id, bigl_alone, Time.current)

      expect(check).to have_been_requested.once
      expect(shop.reload).to have_attributes(status: 'connected', problem: 'no_answer', problem_site: 'bigl')
    end

    it 'stops the shop where the check refuses it too, and nothing more is asked' do
      stub_prom_check(answer: { status: 401 })
      travel(1.minute)

      described_class.call(shop.id, bigl_alone, Time.current)
      asked = prom_asked.size
      poll_again

      expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
      expect(prom_asked.size).to eq(asked)
    end

    it 'does not stop it where the check brings no answer' do
      stub_prom_check(answer: { status: 503 })
      travel(1.minute)

      described_class.call(shop.id, bigl_alone, Time.current)

      expect(shop.reload).to have_attributes(status: 'connected', problem: 'no_answer', problem_site: 'bigl')
    end
  end

  it 'stops at a key that Prom refuses, and asks nothing more' do
    prom_refusals['promua'] = { status: 401, body: '' }

    2.times { poll_again }

    expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
    expect(prom_asked.pluck('project')).to eq(['promua'])
  end

  # As an earlier version left it: it read Prom alone, wrote the place of its
  # list without a turn, and kept no time of a correction.
  describe 'a shop that was connected before Bigl was read' do
    def as_it_was
      shop.feeds.where(key: 'bigl').delete_all
      prom = feed('prom')
      prom.update!(cursor: prom.cursor.sub(/ #\d+\z/, ''))
      Inclamo::MarketplaceMessageKey.where(thread_id: shop.threads.select(:id)).update_all(edited_at: nil)
    end

    before do
      prom_messages.push(prom_message(1, 3.hours.ago), prom_message(2, 1.hour.ago, is_sender: true),
                         prom_message(3, 5.seconds.ago, room_ident: '12_500_buyer'))
      poll
      as_it_was
    end

    it 'goes on where it was, without a gap and with nothing twice' do
      prom_messages.push(prom_message(4, 1.second.from_now), on_bigl(5, 2.hours.ago), on_bigl(6, 2.seconds.from_now))
      before = Message.where(inbox_id: shop.inbox_id).ids

      12.times { poll_again }

      expect(texts).to eq(['Text 1', 'Text 2', 'Text 4'])
      expect(texts('12_500_buyer')).to eq(['Text 3'])
      expect(texts(site: 'bigl')).to eq(['Text 5', 'Text 6'])
      expect(Message.where(inbox_id: shop.inbox_id).ids - before).to have_attributes(size: 3)
      expect(shop.threads.waiting).to be_empty
      expect(states).to eq(%w[working working])
    end

    it 'loses no dialog that was waiting, and no page that was still to come' do
      stub_const('Inclamo::Marketplaces::Adapters::Prom::MESSAGES', 2)
      shop.threads.find_by!(external_id: '12_500_buyer').update!(read_marker: nil)
      dialog('12_500_buyer').message_keys.delete_all
      dialog('12_500_buyer').conversation.destroy!
      (4..8).each { |n| prom_messages << prom_message(n, 1.minute.ago, room_ident: "2#{n}_500_buyer") }
      # In the middle of a second in which more was written than a page holds.
      feed('prom').update!(cursor: "#{61.seconds.ago.strftime('%Y-%m-%dT%H:%M:%S')} 2")

      poll_again
      poll_again

      expect((4..8).flat_map { |n| texts("2#{n}_500_buyer") }).to eq((4..8).map { |n| "Text #{n}" })
      expect(texts('12_500_buyer')).to eq(['Text 3'])
      expect(shop.threads.waiting).to be_empty
    end

    it 'has the new text of what was corrected before, and marks nothing else' do
      prom_correct(1, 'Size 43?', at: 2.hours.ago)
      prom_correct(3, 'Text 3', at: 1.second.ago)

      10.times { poll_again }

      expect(texts).to eq(['Size 43?', 'Text 2'])
      marked = Message.where(inbox_id: shop.inbox_id).select { |message| message.content_attributes.key?('inclamo_edited_at') }
      expect(marked.map(&:content)).to eq(['Size 43?'])
    end

    it 'gets the list of Bigl once, whoever reads it' do
      2.times { shop.add_new_feeds! }
      expect(shop.feeds.pluck(:key)).to contain_exactly('prom', 'bigl')

      shop.feeds.where(key: 'bigl').delete_all
      shop.disconnect!
      Inclamo::MarketplaceConnection.find(shop.id).add_new_feeds!
      expect(shop.feeds.pluck(:key)).to eq(['prom'])
    end
  end
end
