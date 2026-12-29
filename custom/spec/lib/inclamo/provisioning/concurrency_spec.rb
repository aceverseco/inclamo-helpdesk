# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')

# Two requests for one new store at the same moment. Each thread needs its own
# database connection and has to see the other's commit, so this example runs
# outside the transaction the other examples are wrapped in and removes what it
# made.
RSpec.describe Inclamo::Provisioning::Provision do
  self.use_transactional_tests = false

  let(:domain) { "concurrent-#{SecureRandom.hex(4)}.myshopify.com" }
  let(:emails) { ["first-#{SecureRandom.hex(4)}@example.test", "second-#{SecureRandom.hex(4)}@example.test"] }

  def payload(email, shop_domain = domain)
    instance_double(Inclamo::Provisioning::Payload, shop_domain: shop_domain, shop_name: 'Concurrent Store', locale: 'en', timezone: nil,
                                                    admin_email: email, admin_name: 'Concurrent Person', store_access_url: nil,
                                                    user_limit_given?: false, user_limit: nil, password_setup?: true)
  end

  after do
    account_ids = Inclamo::ProvisionedAccount.where(shop_domain: domain).pluck(:account_id).compact
    account_ids |= Account.where(name: 'Concurrent Store').pluck(:id)
    user_ids = User.where(email: [*emails, "owner-#{emails.first}"]).pluck(:id)
    Inclamo::ProvisionedAccount.where(shop_domain: domain).or(Inclamo::ProvisionedAccount.where(account_id: account_ids)).delete_all
    NotificationSetting.where(account_id: account_ids).or(NotificationSetting.where(user_id: user_ids)).delete_all
    AccountUser.where(account_id: account_ids).delete_all
    CannedResponse.where(account_id: account_ids).delete_all
    Label.where(account_id: account_ids).delete_all
    Account.where(id: account_ids).delete_all
    User.where(id: user_ids).delete_all
  end

  def run_together(payloads)
    call_together(payloads.map { |one| described_class.new(one) })
  end

  def call_together(requests)
    start = Queue.new
    threads = requests.map do |request|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          start.pop
          request.call
        end
      end
    end
    requests.size.times { start << :go }
    threads.map(&:value)
  end

  it 'ends with one account and one row, and answers both with the same identifier' do
    # The first to insert the row is held inside its transaction, so the second
    # certainly arrives while the first has not finished.
    allow(AccountBuilder).to receive(:new).and_wrap_original do |original, **arguments|
      sleep 0.5
      original.call(**arguments)
    end

    results = run_together(emails.map { |email| payload(email) })

    rows = Inclamo::ProvisionedAccount.where(shop_domain: domain)
    expect(rows.count).to eq(1)
    expect(Account.where(name: 'Concurrent Store').count).to eq(1)
    expect(results.map { |result| result.account.id }.uniq).to eq([rows.first.account_id])
    expect(results.map(&:outcome)).to contain_exactly('created', 'existed')
    expect(AccountBuilder).to have_received(:new).once

    winner = results.find { |result| result.outcome == 'created' }
    expect(winner.password_setup_url).to be_present
    expect(results.find { |result| result.outcome == 'existed' }.password_setup_url).to be_nil
    expect(rows.first.account.users.count).to eq(1)
    expect(User.where(email: emails).count).to eq(1)
  end

  it 'ends with one account when the same person asks twice at once, and the later link is the one that works' do
    allow(AccountBuilder).to receive(:new).and_wrap_original do |original, **arguments|
      sleep 0.5
      original.call(**arguments)
    end

    results = run_together([payload(emails.first), payload(emails.first)])

    expect(Inclamo::ProvisionedAccount.where(shop_domain: domain).count).to eq(1)
    expect(results.map { |result| result.account.id }.uniq.size).to eq(1)
    expect(User.where(email: emails.first).count).to eq(1)
    expect(AccountUser.where(account_id: results.first.account.id).count).to eq(1)
    expect(results.map(&:admin_is_member)).to eq([true, true])

    # The person never signed in, so the answer about the existing account
    # carries a new link, which replaced the first one.
    created, existed = %w[created existed].map { |outcome| results.find { |result| result.outcome == outcome } }
    token = ->(result) { Rack::Utils.parse_query(URI(result.password_setup_url).query).fetch('reset_password_token') }
    expect(User.with_reset_password_token(token.call(existed))).to eq(User.find_by(email: emails.first))
    expect(User.with_reset_password_token(token.call(created))).to be_nil
  end

  # A user who never confirmed the email is made safe under the lock of their
  # row (Inclamo::Provisioning::Claim).
  describe 'with a person whose user never confirmed the email' do
    let!(:user) { create(:user, email: emails.first, skip_confirmation: false) }

    # The first to have the row is held there, so the other certainly comes
    # while it has not finished.
    def hold_the_first
      allow(Inclamo::Provisioning::Claim).to receive(:unusable_password).and_wrap_original do |original|
        sleep 0.5
        original.call
      end
    end

    def user_of_link(result)
      User.with_reset_password_token(Rack::Utils.parse_query(URI(result.password_setup_url).query).fetch('reset_password_token'))
    end

    it 'makes them safe once for two stores, and the link the first answer carries works' do
      hold_the_first
      results = run_together([payload(emails.first), payload(emails.first, "second-#{domain}")])

      expect(results.map(&:outcome)).to eq(%w[created created])
      expect(Inclamo::Provisioning::Claim).to have_received(:unusable_password).once
      first, second = results.partition(&:claimed).map(&:sole)
      expect(first.claimed.user_id).to eq(user.id)
      expect(user_of_link(first)).to eq(user)
      expect(second.password_setup_url).to be_nil
      expect(user.reload).to be_confirmed
      expect(user.accounts).to match_array(results.map(&:account))
    end

    it 'makes them safe once for a repeated request and an entry, and both answers work' do
      account = described_class.new(payload(emails.second)).call.account
      create(:account_user, account: account, user: user, role: :agent, inviter: account.administrators.sole)
      allow(Inclamo::Provisioning::EntryPass).to receive(:issue).and_return('an address')
      body = { contract: 1, staff: { email: emails.first, email_verified: true } }.to_json
      hold_the_first
      existed, entered = call_together([described_class.new(payload(emails.first)), Inclamo::Provisioning::Entry.new(domain, body)])

      expect([existed.outcome, entered.outcome]).to eq(%w[existed entry_given])
      expect(Inclamo::Provisioning::Claim).to have_received(:unusable_password).once
      expect([existed.claimed, entered.claimed].compact.sole.user_id).to eq(user.id)
      expect(user_of_link(existed)).to eq(user)
      expect(user.reload).to be_confirmed
    end

    # What the stranger's browser is answered while the account is being made.
    # Their request is let in with the session that still works while the claim
    # is not committed, and waits for it to write.
    def stranger_asks_meanwhile(method, path)
      headers = user.create_new_auth_token.slice('access-token', 'token-type', 'client', 'expiry', 'uid')
      claimed = Queue.new
      allow(AccountBuilder).to receive(:new).and_wrap_original do |original, **arguments|
        claimed << :go
        sleep 2
        original.call(**arguments)
      end
      stranger = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          claimed.pop
          session = ActionDispatch::Integration::Session.new(Rails.application)
          session.public_send(method, path, headers: headers)
          session.response
        rescue ActiveRecord::StaleObjectError
          nil
        end
      end

      [call_together([described_class.new(payload(emails.first))]).sole, stranger.value]
    end

    it 'gives the holder of the earlier session no API key when they ask for one meanwhile' do
      _result, answer = stranger_asks_meanwhile(:post, '/api/v1/profile/reset_access_token')

      expect(answer&.status).to be_in([nil, 401, 409])
      expect(answer&.body.to_s).not_to include(user.reload.access_token.token)
      expect(user).to be_confirmed
    end

    it 'does not let the holder of the earlier session delete the user meanwhile' do
      result, answer = stranger_asks_meanwhile(:delete, '/auth')

      expect(answer&.status).to be_in([nil, 401, 404, 409])
      expect(user_of_link(result)).to eq(user)
      expect(user.reload.accounts).to contain_exactly(result.account)
    end

    # The stranger asked to move the user to an email of their own, and opens
    # the letter at the same moment: it has moved them and is not committed yet.
    def while_a_letter_moves_them
      user.update_columns(unconfirmed_email: emails.second)
      moved = Queue.new
      letter = apart do
        ActiveRecord::Base.transaction do
          User.find(user.id).confirm
          moved << true
          sleep 1
        end
      end
      moved.pop(timeout: 10)
      yield.tap { letter.join }
    end

    it 'gives the account to a new user when a letter moves the one there was to another email meanwhile' do
      result = while_a_letter_moves_them { described_class.new(payload(emails.first)).call }

      expect(user.reload).to have_attributes(email: emails.second, confirmed_at: be_present)
      expect(user.accounts).to be_empty
      expect(result.claimed).to be_nil
      expect(result.account.users.sole).to have_attributes(email: emails.first, confirmed_at: be_present)
      expect(user_of_link(result)).to eq(result.account.users.sole)
    end

    it 'lets nobody in when a letter moves the invited user to another email meanwhile' do
      account = described_class.new(payload("owner-#{emails.first}")).call.account
      create(:account_user, account: account, user: user, role: :agent, inviter: account.administrators.sole)
      body = { contract: 1, staff: { email: emails.first, email_verified: true } }.to_json

      result = while_a_letter_moves_them { Inclamo::Provisioning::Entry.new(domain, body).call }

      expect(result).to have_attributes(outcome: 'entry_not_a_user', user_id: nil, claimed: nil)
      expect(user.reload.email).to eq(emails.second)
    end
  end

  # Chatwoot queues the deletion of a person removed from their last account.
  it 'keeps a user whose deletion was queued before, when it runs meanwhile' do
    person = create(:user, email: emails.first)
    request = -> { described_class.new(payload(emails.first)).call }
    deletion = -> { Inclamo::RemovedAgentJob.perform_now(User.find(person.id)) }

    waited, result, = one_held(AccountBuilder, :new, request, deletion)

    expect(waited).to be(true)
    expect(person.reload.accounts).to contain_exactly(result.account)
  end
end
