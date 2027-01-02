# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')

# The job of every minute: which accounts the store app is told of, what it is
# told and in which order, and what its answers do (docs/app-website-account.md).
RSpec.describe Inclamo::WebsiteAccountNotices::Run do
  include_context 'with the app told of website accounts'

  let(:start) { Time.utc(2026, 12, 29, 10) }
  let(:some_digest) { a_string_matching(/\A\h{64}\z/) }

  # The job a minute later, as often as told.
  def run_later(length = 1.minute)
    travel(length)
    run
  end

  before { travel_to(start) }
  after { travel_back }

  describe 'an account the app does not know' do
    it 'is told as active, with its creation time and its site, and nothing about a person' do
      stub_app
      account = website_account(created_at: Time.utc(2026, 12, 1, 8, 30, 15.75r))

      run

      expect(said.map(&:first)).to eq([account.id])
      expect(said.first.second).to eq('contract' => 2, 'helpdesk_url' => ProvisioningRequests::HELPDESK_URL, 'state' => 'active',
                                      'created_at' => '2026-12-01T08:30:15Z', 'site_url' => 'https://site.example',
                                      'language' => 'en', 'move_site' => nil, 'articles' => [])
      expect(notice_of(account)).to have_attributes(confirmed_state: 'active', confirmed_address: some_digest, sending_state: nil,
                                                    request_id: nil, attempts: 0, last_code: nil, held_until: nil, stopped_at: nil, waiting_since: nil,
                                                    account_created_at: Time.utc(2026, 12, 1, 8, 30, 15.75r))
    end

    it 'gets the user limit of the answer, and is not told of again' do
      stub_app { |id, _| confirmation(id, 'active', userLimit: 7) }
      account = website_account(limits: { 'agents' => 5, 'inboxes' => 3 })

      run
      5.times { run_later(1.day) }

      expect(account.reload.limits).to eq('agents' => 7, 'inboxes' => 3)
      expect(said.size).to eq(1)
    end

    it 'keeps its user limit when the answer names none or one that does not read, and counts as told' do
      accounts = Array.new(3) { website_account(limits: { 'agents' => 5 }) }
      limits = { accounts[0].id => 5000, accounts[1].id => '7' }
      stub_app { |id, _| limits.key?(id) ? confirmation(id, 'active', userLimit: limits[id]) : confirmation(id, 'active').except(:userLimit) }

      log = logged { run }

      expect(accounts.map { |account| account.reload.limits }).to all(eq('agents' => 5))
      expect(accounts.map { |account| notice_of(account).confirmed_state }).to all(eq('active'))
      expect(log.scan('the app\'s limit of users does not read').size).to eq(2)
    end

    it 'has no limit any more when the answer says null, as in the app\'s request for a store' do
      stub_app { |id, _| confirmation(id, 'active', userLimit: nil) }
      account = website_account(limits: { 'agents' => 5 })

      run

      expect(Inclamo::UserLimit.of(account.reload)).to be_nil
    end

    it 'counts as told when its limit could not be written, which the log says' do
      stub_app
      account = website_account
      allow(Inclamo::UserLimit).to receive(:write!).and_raise(ActiveRecord::RecordInvalid)

      log = logged { run }

      expect(notice_of(account).confirmed_state).to eq('active')
      expect(log).to include("account #{account.id}: the app's limit of users was not written: ActiveRecord::RecordInvalid")
    end

    it 'is told of whenever it was made, also long before there were notices' do
      stub_app
      old = travel_to(start - 90.days) { website_account }

      run

      expect(said).to contain_exactly([old.id, hash_including('state' => 'active', 'created_at' => '2026-09-30T10:00:00Z'), anything])
    end

    it 'is made while the app is down, works, and is told without anybody\'s help when the app answers again' do
      stub_app { Errno::ECONNREFUSED.new }
      person = { email: 'alex@example.test', website_url: 'https://example.com', language: 'uk', made_via: 'google' }
      made = Inclamo::Provisioning::WebsiteAccountForProvedEmail.new(**person, terms: { version: '2026-12', accepted_at: start }).call
      # Nothing was asked while the person signed up.
      expect(said).to be_empty
      7.times { run_later(15.minutes) }
      expect(made.account.reload).to have_attributes(status: 'active', limits: { 'agents' => 5 })
      expect(notice_of(made.account).confirmed_state).to be_nil

      said.clear
      stub_app
      6.times { run_later(15.minutes) }

      expect(said).to contain_exactly([made.account.id, hash_including('state' => 'active', 'created_at' => '2026-12-29T10:00:00Z'), anything])
      expect(notice_of(made.account).confirmed_state).to eq('active')
      expect(lines).to be_empty
    end

    it 'is told as suspended when it is, and an app that holds nothing of it has confirmed that' do
      stub_app { |id, _| { contract: 2, account_id: id, outcome: 'none' } }
      account = website_account(status: :suspended)

      2.times { run_later }

      expect(states_said).to eq(%w[suspended])
      expect(notice_of(account)).to have_attributes(confirmed_state: 'suspended', confirmed_address: some_digest)
    end

    it 'is not told of when it is gone before the first run' do
      stub_app
      website_account.destroy!

      run

      expect(said).to be_empty
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
    end
  end

  it 'never says a word of an account of another origin' do
    stub_app
    stores = create(:account)
    Inclamo::ProvisionedAccount.create!(shop_domain: ProvisioningRequests::STORE, account: stores, state: 'active')
    by_hand = create(:account)

    run
    [stores, by_hand].each { |account| account.update!(status: :suspended) }
    run_later
    [stores, by_hand].each(&:destroy!)
    run_later

    expect(said).to be_empty
    expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
  end

  describe 'an account that changes' do
    let(:account) { website_account }

    before do
      stub_app
      account
      run
      said.clear
    end

    it 'is told as suspended, and as active when it is restored' do
      account.update!(status: :suspended)
      run_later
      account.update!(status: :active)
      run_later(1.day)
      run_later

      expect(states_said).to eq(%w[suspended active])
      expect(request_ids.uniq.size).to eq(2)
      expect(notice_of(account).confirmed_state).to eq('active')
    end

    it 'is told as suspended and then as erased when it is deleted while active, both with the creation time sent before' do
      created = account.created_at.utc.iso8601
      account.destroy!

      run_later
      expect(states_said).to eq(%w[suspended])
      expect(Inclamo::WebsiteAccountNotice.sole).to have_attributes(account_id: account.id, confirmed_state: 'suspended')

      run_later
      expect(states_said).to eq(%w[suspended erased])
      expect(said.map { |_, body| body['created_at'] }.uniq).to eq([created])
      expect(said.map { |_, body| body['site_url'] }).to eq([nil, nil])
      expect(request_ids.uniq.size).to eq(2)
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)

      run_later
      expect(said.size).to eq(2)
    end

    it 'is told as erased only, when the app confirmed the suspension before' do
      account.update!(status: :suspended)
      run_later
      account.destroy!
      run_later

      expect(states_said).to eq(%w[suspended erased])
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
    end

    it 'is told as suspended first when it was restored since, and the app gave no answer to that' do
      account.update!(status: :suspended)
      run_later
      account.update!(status: :active)
      stub_app { SocketError.new('gone') }
      run_later
      account.destroy!
      stub_app
      said.clear
      2.times { run_later(1.hour) }

      expect(states_said).to eq(%w[suspended erased])
    end

    it 'is told again as active when the answer to its suspension was lost and it is restored meanwhile' do
      account.update!(status: :suspended)
      stub_app { SocketError.new('lost') }
      run_later
      account.update!(status: :active)
      stub_app { |id, body| confirmation(id, body['state'], outcome: 'restored') }
      said.clear
      run_later(1.hour)

      expect(states_said).to eq(%w[active])
      expect(notice_of(account)).to have_attributes(confirmed_state: 'active', sending_state: nil)
    end

    it 'is told as it is at each try, under another id for another state' do
      account.update!(status: :suspended)
      answers = [SocketError.new('gone'), SocketError.new('gone')]
      stub_app do |id, body|
        # Restored while the app is being asked for the first time.
        account.update!(status: :active) if answers.size == 2
        answers.shift || confirmation(id, body['state'])
      end

      run_later

      expect(states_said).to eq(%w[suspended active active])
      expect(request_ids[1]).to eq(request_ids[2])
      expect(request_ids[0]).not_to eq(request_ids[1])
      expect(notice_of(account).confirmed_state).to eq('active')
    end
  end

  describe 'a state another than the one that was refused' do
    let!(:account) { website_account }

    before do
      stub_app
      run
    end

    # The app refuses what it is told next, once, and answers again afterwards.
    def refused_once(answer)
      answers = [answer]
      stub_app { |id, body| answers.shift || confirmation(id, body['state']) }
      yield
      run_later
      said.clear
    end

    def move(address = 'https://new.example')
      account.inboxes.sole.channel.update!(website_url: address)
    end

    it 'is told with the next run and not an hour later, while the one that was refused waits out the hour' do
      refused_once(refusal(401, 'unauthorized')) { move }

      5.times { run_later }
      expect(said).to be_empty

      account.update!(status: :suspended)
      run_later
      expect(states_said).to eq(%w[suspended])
      expect(notice_of(account)).to have_attributes(confirmed_state: 'suspended', sending_state: nil)
    end

    it 'has a pause of its own when it is refused too' do
      refused_once(refusal(401, 'unauthorized')) { account.update!(status: :suspended) }

      account.update!(status: :active)
      stub_app { refusal(401, 'unauthorized') }
      59.times { run_later }

      expect(states_said).to eq(%w[active])
    end

    it 'waits five minutes when the app named a longer time, for a suspension and for an erasure' do
      refused_once(refusal(503, 'unavailable', retry_after: '86400')) { move }

      account.update!(status: :suspended)
      4.times { run_later }
      expect(said).to be_empty
      run_later
      expect(states_said).to eq(%w[suspended])

      refused_once(refusal(503, 'unavailable', retry_after: '86400')) { move('https://third.example') }
      account.destroy!
      4.times { run_later }
      expect(said).to be_empty
      run_later
      # The app has not confirmed what it was told last, so the suspension is said again.
      expect(states_said).to eq(%w[suspended])
      run_later
      expect(states_said).to eq(%w[suspended erased])
    end

    it 'waits no longer than the app named, when that is less than five minutes' do
      refused_once(refusal(503, 'unavailable', retry_after: '60')) { move }

      account.update!(status: :suspended)
      run_later
      expect(states_said).to eq(%w[suspended])
    end

    it 'keeps the time the app named when it is "active", also after a suspension' do
      refused_once(refusal(503, 'unavailable', retry_after: '7200')) { account.update!(status: :suspended) }

      account.update!(status: :active)
      run_later(2.hours - 1.minute)
      expect(said).to be_empty
      run_later
      expect(states_said).to eq(%w[active])
    end

    it 'is not each look at an account that is gone: its suspension waits, and nothing is erased before it is confirmed' do
      account.update!(status: :suspended)
      run_later
      refused_once(SocketError.new('gone')) { account.update!(status: :active) }
      account.destroy!
      said.clear
      stub_app { refusal(401, 'unauthorized') }

      61.times { run_later }
      expect(states_said).to eq(%w[suspended suspended])

      stub_app
      run_later(1.hour)
      run_later
      expect(states_said).to eq(%w[suspended suspended suspended erased])
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
    end
  end

  describe 'the app\'s answers' do
    let!(:account) { website_account }

    def notice
      notice_of(account)
    end

    # The next attempt comes with the first run after `length` and not before.
    def expect_next_after(length)
      said.clear
      travel_to(start + length - 1.second) { run }
      expect(said).to be_empty
      travel_to(start + length) { run }
      expect(said).not_to be_empty
    end

    it 'no answer: three tries, 1 and 3 seconds apart, with one id and a signature of their own, then a minute later' do
      stub_app { Errno::ECONNREFUSED.new }
      allow(Kernel).to receive(:sleep) { |seconds| travel(seconds.seconds) }

      run

      expect(Kernel).to have_received(:sleep).with(1).ordered
      expect(Kernel).to have_received(:sleep).with(3).ordered
      expect(states_said).to eq(%w[active active active])
      expect(request_ids.uniq.size).to eq(1)
      stamps = said.map { |_, _, headers| headers['X-Inclamo-Timestamp'].to_i }
      expect(stamps).to eq([0, 1, 4].map { |seconds| (start + seconds).to_i })
      expect(said.map { |_, _, headers| headers['X-Inclamo-Signature'] }.uniq.size).to eq(3)
      expect(notice).to have_attributes(confirmed_state: nil, sending_state: 'active', last_code: 'no_answer', attempts: 3, held_until: nil,
                                        stopped_at: nil)
      expect(lines).to be_empty

      first_id = request_ids.first
      expect_next_after(1.minute + 4.seconds)
      expect(request_ids.uniq).to eq([first_id])
    end

    it 'a server error without a time: as no answer' do
      stub_app { refusal(502) }

      run

      expect(said.size).to eq(3)
      expect(notice.last_code).to eq('http_502')
      expect(lines).to be_empty
      expect_next_after(1.minute)
    end

    it 'an app that stays away: twice as long after each three tries, an hour at most, and from the start once it was told' do
      stub_app { Errno::ECONNREFUSED.new }
      waits = lambda do |times|
        Array.new(times) do
          run
          (notice.next_attempt_at - Time.current).to_i.seconds.in_minutes.to_i.tap { travel_to(notice.next_attempt_at) }
        end
      end
      expect(waits.call(9)).to eq([1, 2, 4, 8, 16, 32, 60, 60, 60])

      stub_app
      run
      expect(notice.confirmed_state).to eq('active')
      account.update!(status: :suspended)
      stub_app { refusal(500) }
      expect(waits.call(2)).to eq([1, 2])
    end

    it 'away for a moment: what changed meanwhile is told within two minutes once it is back' do
      stub_app { refusal(503) }
      run
      stub_app
      said.clear
      travel(30.seconds)
      create(:article, account: account, portal: create(:portal, account: account), title: 'Delivery')

      2.times { run_later }

      expect(said.sole.second['articles'].pluck('title')).to eq(['Delivery'])
    end

    it 'an answer at the second try: told, and no third' do
      answers = [Errno::ECONNRESET.new]
      stub_app { |id, body| answers.shift || confirmation(id, body['state']) }

      run

      expect(said.size).to eq(2)
      expect(notice.confirmed_state).to eq('active')
    end

    it 'busy for a time it names: not before that, with the same id' do
      stub_app { refusal(503, 'unavailable', retry_after: '60') }

      run
      first_id = request_ids.sole

      expect(Kernel).not_to have_received(:sleep)
      expect(notice.last_code).to eq('unavailable')
      expect_next_after(60.seconds)
      expect(request_ids).to eq([first_id])
      expect(lines).to be_empty
    end

    it 'too many new accounts: not before the time it names, and after a day at the latest' do
      stub_app { refusal(429, 'rate_limited', retry_after: (3 * 86_400).to_s) }

      run

      expect(said.size).to eq(1)
      expect_next_after(1.day)
    end

    it 'a time to wait that does not read: three tries and a minute for a 503, an hour for a 429' do
      stub_app { refusal(503, 'unavailable', retry_after: 'soon') }
      run
      expect(said.size).to eq(3)
      expect_next_after(1.minute)

      travel(1.day)
      said.clear
      stub_app { refusal(429, 'rate_limited', retry_after: 'soon') }
      run
      expect(said.size).to eq(1)
      expect(notice.next_attempt_at).to eq(1.hour.from_now)
    end

    it 'a page with a success: tried again, and the operator is alarmed' do
      stub_app { { status: 200, body: '<html>Welcome</html>' } }

      run

      expect(said.size).to eq(3)
      expect(notice).to have_attributes(confirmed_state: nil, last_code: 'unreadable')
      expect(lines.sole).to include('1 website account', 'is not the app')
      expect_next_after(1.hour)
    end

    it 'another account or another state: not told, and the operator is alarmed' do
      stub_app { |id, _| confirmation(id + 1, 'active') }
      run
      expect(notice).to have_attributes(confirmed_state: nil, last_code: 'other_account')

      stub_app { |id, _| confirmation(id, 'active', state: 'suspended') }
      run_later(1.hour)
      expect(notice).to have_attributes(confirmed_state: nil, last_code: 'other_state')
      expect(lines.map { |line| line[/it answered \w+/] }).to eq(['it answered other_account', 'it answered other_state'])
    end

    it 'the very copy of a request: again with the next run, with the same id and a new time' do
      answers = [refusal(409, 'request_id_reused')]
      stub_app { |id, body| answers.shift || confirmation(id, body['state']) }

      run
      run_later

      expect(said.size).to eq(2)
      expect(request_ids.uniq.size).to eq(1)
      expect(said.map { |_, _, headers| headers['X-Inclamo-Timestamp'] }.uniq.size).to eq(2)
      expect(notice.confirmed_state).to eq('active')
      expect(lines).to be_empty
    end

    it 'an account it holds as active that is erased here: the suspension first, and the operator is alarmed' do
      held = 'active'
      stub_app do |id, body|
        next refusal(409, 'account_active') if body['state'] == 'erased' && held == 'active'

        held = body['state'] unless body['state'] == 'suspended' && said.size == 2
        confirmation(id, body['state'])
      end
      run
      account.destroy!

      5.times { run_later }

      expect(states_said).to eq(%w[active suspended erased suspended erased])
      expect(request_ids.uniq.size).to eq(5)
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
      expect(lines.sole).to include('held 1 website account', 'as active')
    end

    %w[account_has_merchant account_mismatch account_erased].each do |code|
      it "#{code}: stopped, the operator is alarmed, and the account goes on working" do
        stub_app { refusal(409, code) }

        run
        3.times { run_later(1.day) }

        expect(said.size).to eq(1)
        expect(notice).to have_attributes(stopped_at: start, last_code: code)
        expect(account.reload).to be_active
        expect(lines.size).to eq(1)
        expect(lines.sole).to include("1 website account (#{account.id})", 'inclamo:website_accounts:retry')
      end
    end

    it 'account_erased for an account that is gone here too: nothing is left to tell, and nobody has to know' do
      stub_app
      run
      account.destroy!
      stub_app { refusal(409, 'account_erased') }

      3.times { run_later }

      expect(states_said).to eq(%w[active suspended])
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
      expect(lines).to be_empty
    end

    it 'an account that stopped as erased is asked about once more when it is gone here, and forgotten' do
      stub_app { refusal(409, 'account_erased') }
      run
      3.times { run_later }
      expect(said.size).to eq(1)

      account.destroy!
      3.times { run_later }

      expect(states_said).to eq(%w[active suspended])
      expect(Inclamo::WebsiteAccountNotice.count).to eq(0)
      expect(lines.size).to eq(1)
    end

    it 'an account that stopped as erased and is gone here is told as any other, when the app holds it all the same' do
      stub_app { refusal(409, 'account_erased') }
      run
      account.destroy!
      stub_app { refusal(409, 'account_mismatch') }
      3.times { run_later(1.day) }

      expect(states_said).to eq(%w[active suspended])
      expect(Inclamo::WebsiteAccountNotice.sole).to have_attributes(last_code: 'account_mismatch', stopped_at: start + 1.day)
    end

    it 'any other refusal: one try, an hour later again, and the operator is alarmed' do
      [[401, 'unauthorized'], [403, 'installation_mismatch'], [403, 'website_accounts_off'], [404], [404, 'not_found'], [405, 'method_not_allowed'],
       [413, 'invalid_request'], [422, 'contract_unsupported'], [409, 'something_new']].each do |status, code|
        said.clear
        lines.clear
        forget_alarms
        stub_app { refusal(status, code) }

        run

        expect(said.size).to eq(1)
        expect(notice).to have_attributes(confirmed_state: nil, stopped_at: nil, last_code: code || 'http_404', next_attempt_at: 1.hour.from_now)
        expect(lines.size).to eq(1)
        travel(1.hour)
      end
    end

    it 'does not follow a redirect, which is no confirmation' do
      stub_app { { status: 308, body: '', headers: { 'Location' => 'https://elsewhere.example.test/' } } }

      run

      expect(a_request(:any, /elsewhere/)).not_to have_been_made
      expect(notice).to have_attributes(confirmed_state: nil, last_code: 'redirect')
      expect(lines.sole).to include('leads to another address')
    end
  end

  describe 'the site\'s address' do
    let(:channel) { account.inboxes.sole.channel }
    let(:account) { website_account(website_url: 'https://old.example/shop?from=mail') }

    def addresses_said
      said.map { |_, body| body['site_url'] }
    end

    it 'is told again when it is corrected, with the state the account has' do
      stub_app
      account
      run
      channel.update!(website_url: 'https://new.example')
      run_later
      run_later

      expect(addresses_said).to eq(%w[https://old.example https://new.example])
      expect(states_said).to eq(%w[active active])
      expect(request_ids.uniq.size).to eq(2)

      account.update!(status: :suspended)
      run_later
      channel.update!(website_url: 'https://third.example')
      run_later
      expect(said.last.second).to include('state' => 'suspended', 'site_url' => 'https://third.example')
    end

    it 'is read as people write it: without a scheme, with a path, in letters of another alphabet' do
      stub_app
      written = {
        'acme.example' => 'https://acme.example',
        ' Shop.Example/catalog?from=mail ' => 'https://shop.example',
        'https://shop.example/кошик' => 'https://shop.example',
        'https://магазин.укр' => 'https://xn--80aairftm.xn--j1amh',
        'Магазин.укр:8443/кошик' => 'https://xn--80aairftm.xn--j1amh:8443'
      }
      accounts = written.keys.index_with { |address| website_account(website_url: address) }

      run

      expect(accounts.transform_values { |one| said.assoc(one.id).second['site_url'] }).to eq(written)
      expect(lines).to be_empty
    end

    it 'that does not read is not named, so that the app keeps the one it has, and the operator gets one line without it' do
      stub_app
      account
      run
      channel.update!(website_url: 'our new shop')
      3.times { run_later(1.day) }

      expect(said.map { |_, body| body.values_at('state', 'site_url') + [body.key?('site_url')] })
        .to eq([['active', 'https://old.example', true], ['active', nil, false]])
      expect(notice_of(account)).to have_attributes(confirmed_state: 'active', last_code: 'address_unreadable')
      expect(lines.sole).to include("1 website account (#{account.id})", 'does not read')
      expect(lines.sole).not_to include('our new shop')

      channel.update!(website_url: 'our-new-shop.example')
      run_later
      expect(addresses_said.last).to eq('https://our-new-shop.example')
      expect(notice_of(account).last_code).to be_nil
    end

    it 'that does not read is not told again every day to an app that reads no addresses' do
      stub_app { |id, _| confirmation(id, 'active').except(:site_url) }
      website_account(website_url: 'our new shop')

      run
      3.times { run_later(1.day) }

      expect(said.size).to eq(1)
    end

    it 'is that of the oldest website inbox that has its settings, so that one without them is not told of for ever' do
      stub_app
      create(:channel_widget, account: account, website_url: 'https://second.example')
      # Left behind by a repair of the database by hand.
      Channel::WebWidget.where(id: account.inboxes.order(:id).first.channel_id).delete_all

      5.times { run_later }

      expect(addresses_said).to eq(%w[https://second.example])
      expect(notice_of(account).confirmed_address).to match(/\A\h{64}\z/)
    end

    it 'is that of the oldest website inbox, and none when that is http:// or there is no such inbox' do
      stub_app { |id, body| confirmation(id, 'active', site_url: body['site_url'] ? 'taken' : 'none') }
      create(:channel_widget, account: account, website_url: 'https://second.example')
      without = website_account(website_url: nil)
      create(:inbox, account: without, channel: create(:channel_api, account: without))
      not_https = website_account(website_url: 'http://plain.example')
      no_scheme = website_account(website_url: 'plain.example')

      2.times { run_later }

      expect(said.map { |id, body| [id, body['site_url']] })
        .to contain_exactly([account.id, 'https://old.example'], [without.id, nil], [not_https.id, nil], [no_scheme.id, 'https://plain.example'])
      expect(said.map(&:second)).to all(have_key('site_url'))
      expect(lines).to be_empty

      account.inboxes.order(:id).first.destroy!
      run_later
      expect(said.last.second['site_url']).to eq('https://second.example')
    end

    it 'is none for an account made without a site, with no wish to read one, until its team names it' do
      stub_app
      channel = Inclamo::Provisioning::WebsiteAccountForProvedEmail
                .new(email: 'olena@example.test', website_url: nil, language: 'en', made_via: 'operator').call.account.inboxes.sole.channel
      run
      channel.update!(website_url: 'https://www.instagram.com/candles')
      run_later
      expect(said.map { |_, body| body.values_at('site_url', 'move_site') }.uniq).to eq([[nil, nil]])
      expect(said.first.second).to include('site_url' => nil, 'move_site' => nil)
      expect(lines).to be_empty

      channel.update!(website_url: 'https://candles.example')
      run_later
      expect(said.last.second).to include('site_url' => 'https://candles.example', 'move_site' => nil)
    end

    it 'that the app refused is not told again before it changes, and the operator gets one line without it' do
      stub_app { |id, body| confirmation(id, 'active', site_url: body['site_url'].include?('old') ? 'refused' : 'taken') }
      account

      run
      3.times { run_later(1.day) }

      expect(said.size).to eq(1)
      expect(notice_of(account).confirmed_state).to eq('active')
      expect(lines.sole).to include("1 website account (#{account.id})", 'refused the address')
      expect(lines.sole).not_to include('old.example')

      channel.update!(website_url: 'https://new.example')
      run_later
      expect(addresses_said).to eq(%w[https://old.example https://new.example])
      expect(notice_of(account).last_code).to be_nil
    end

    it 'is told once a day to an app that does not read it, until it does; the state counts as told' do
      reads = false
      stub_app { |id, _| reads ? confirmation(id, 'active') : confirmation(id, 'active').except(:site_url) }
      account

      run
      expect(notice_of(account)).to have_attributes(confirmed_state: 'active', confirmed_address: nil, waiting_since: nil)
      run_later(23.hours)
      expect(said.size).to eq(1)
      run_later(1.hour)
      expect(said.size).to eq(2)

      reads = true
      run_later(6.days)
      3.times { run_later(1.day) }

      expect(said.size).to eq(3)
      expect(notice_of(account).confirmed_address).to match(/\A\h{64}\z/)
      expect(lines).to be_empty
    end

    it 'does not hold up a change of the state or another address, when the app does not read it' do
      stub_app { |id, body| confirmation(id, body['state']).except(:site_url) }
      account
      run

      account.update!(status: :suspended)
      run_later
      channel.update!(website_url: 'https://new.example')
      run_later
      run_later

      expect(said.map { |_, body| body.values_at('state', 'site_url') })
        .to eq([%w[active https://old.example], %w[suspended https://old.example], %w[suspended https://new.example]])
    end
  end

  describe 'a run' do
    it 'tells of a hundred accounts at most, those due longest first' do
      stub_const("#{described_class}::NOTICES", 2)
      stub_app
      accounts = Array.new(3) { website_account }
      Inclamo::WebsiteAccountNotice.make_missing
      notice_of(accounts[2]).update!(next_attempt_at: 1.hour.ago)

      run
      expect(said.map(&:first)).to eq([accounts[2].id, accounts[0].id])
      run_later
      expect(said.last.first).to eq(accounts[1].id)
    end

    it 'begins no other account when its time is up, and leaves it to the next' do
      stub_const("#{described_class}::SECONDS", 0)
      stub_app
      website_account

      expect(logged { run }).to include('1 left to the next run')
      expect(said).to be_empty
    end

    it 'goes on after an account it fails for, which is tried again in an hour' do
      stub_app
      broken, other = Array.new(2) { website_account }
      allow(Inclamo::Provisioning::AppRequest).to receive(:new).and_call_original
      allow(Inclamo::Provisioning::AppRequest).to receive(:new).with(hash_including(url: account_url(broken.id)))
                                                               .and_raise(ArgumentError, 'team@example.test')

      log = logged { run }
      expect(said.map(&:first)).to eq([other.id])
      expect(log).to include('failed: ArgumentError')
      expect(log).not_to include('team@example.test')
      expect(notice_of(broken)).to have_attributes(last_code: 'failed', attempts: 1, next_attempt_at: 1.hour.from_now, held_until: nil,
                                                   sending_state: 'active')

      allow(Inclamo::Provisioning::AppRequest).to receive(:new).and_call_original
      59.times { run_later }
      expect(said.size).to eq(1)
      run_later
      expect(said.last.first).to eq(broken.id)
      expect(notice_of(broken)).to have_attributes(confirmed_state: 'active', last_code: nil)
    end

    it 'tries again when its hold has run out, when not even the failure could be written down' do
      stub_app
      account = website_account
      Inclamo::WebsiteAccountNotice.make_missing
      allow(Inclamo::WebsiteAccountNotice).to receive(:find).and_raise(ActiveRecord::ConnectionNotEstablished)

      expect(logged { run }).to include('failed: ActiveRecord::ConnectionNotEstablished')
      allow(Inclamo::WebsiteAccountNotice).to receive(:find).and_call_original
      run_later
      expect(said).to be_empty
      run_later
      expect(said.map(&:first)).to eq([account.id])
    end

    it 'takes over after a worker that died while it held a notice, with what was being said' do
      stub_app
      account = website_account
      Inclamo::WebsiteAccountNotice.make_missing
      Inclamo::WebsiteAccountNotice.hold(notice_of(account).id).write(sending_state: 'active', request_id: SecureRandom.uuid, attempts: 1)
      id = notice_of(account).request_id

      run_later(119.seconds)
      expect(said).to be_empty
      run_later(1.second)
      expect(request_ids).to eq([id])
      expect(notice_of(account).confirmed_state).to eq('active')
    end

    it 'says nothing twice when another worker told the app between its look and its hold' do
      stub_app
      account = website_account
      Inclamo::WebsiteAccountNotice.make_missing
      id = notice_of(account).id
      2.times { Inclamo::WebsiteAccountNotices::Telling.new(id, app_address: WebsiteAccountNoticeStubs::APP_URL).call }

      expect(said.size).to eq(1)
      expect(notice_of(account).held_until).to be_nil
    end

    it 'writes nothing of its answer when its time with the notice had run out and another has it' do
      account = website_account
      Inclamo::WebsiteAccountNotice.make_missing
      stub_app do |id, body|
        Inclamo::WebsiteAccountNotice.update_all(held_until: 1.hour.from_now) # rubocop:disable Rails/SkipsModelValidations
        confirmation(id, body['state'])
      end

      run

      expect(notice_of(account)).to have_attributes(confirmed_state: nil, held_until: 1.hour.from_now)
    end

    it 'asks nobody while the address or the secret is missing, and catches up when both are there' do
      stub_app
      website_account

      with_modified_env(INCLAMO_APP_URL: nil) { run }
      with_modified_env(INCLAMO_APP_URL: 'http://app.example.test/helpdesk') { run }
      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: 'short') { run }
      expect(said).to be_empty
      expect(Inclamo::WebsiteAccountNotice.sole).to have_attributes(attempts: 0, waiting_since: start)

      run_later
      expect(states_said).to eq(%w[active])
    end
  end

  describe 'what is kept of a request' do
    it 'is a record with the id, the account and the outcome, and a line in the log, without a secret, a body or a website' do
      account = website_account(name: 'Alex Example', website_url: 'https://private-site.example')
      answers = [refusal(401, 'unauthorized'), Errno::ECONNREFUSED.new, { status: 200, body: 'page' }, confirmation(account.id, 'active')]
      stub_app { answers.shift }

      log = logged do
        run
        run_later(1.hour)
      end

      events = Inclamo::ProvisioningEvent.where(account_id: account.id).order(:id)
      expect(events.pluck(:outcome)).to eq(%w[notice_refused:unauthorized notice_no_answer notice_invalid:unreadable notice_active])
      expect(events.pluck(:request_id).uniq).to eq(request_ids.uniq)
      expect(events.pluck(:shop_domain).uniq).to eq([nil])
      expect(log).to include("account #{account.id}, active: notice_refused:unauthorized (status 401", 'notice_no_answer (status none',
                             'notice_active (status 200')
      [log, events.map(&:attributes).to_json, notice_of(account).attributes.to_json, lines.join].each do |text|
        expect(text).not_to include(ProvisioningRequests::SECRET)
        expect(text).not_to match(/sha256=|private-site|Alex Example|helpdesk_url|chat\.example/)
      end
    end

    it 'names no account in the record once that is gone, and names it in the log' do
      stub_app
      account = website_account
      run
      account.destroy!

      log = logged { 2.times { run_later } }

      expect(Inclamo::ProvisioningEvent.where(outcome: %w[notice_suspended notice_erased]).pluck(:account_id)).to eq([nil, nil])
      expect(log).to include("account #{account.id}, suspended: notice_suspended", "account #{account.id}, erased: notice_erased")
      expect(log).not_to include('not recorded')
    end
  end
end
