# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::WebsiteAccount do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:accepted) { { terms_version: '2026-12', terms_accepted_at: Time.utc(2026, 12, 28, 10) } }

  def record(**with)
    described_class.create!(account: account, user: user, made_via: 'google', language: 'uk', **accepted, **with)
  end

  # Past the model, in a savepoint of its own: a refused statement leaves the
  # example's transaction usable.
  def written(columns)
    described_class.transaction(requires_new: true) { described_class.update_all(columns) } # rubocop:disable Rails/SkipsModelValidations
  end

  it 'says that an account belongs to a website, and of no other account' do
    record

    expect(described_class.account?(account)).to be(true)
    expect(described_class.account?(create(:account))).to be(false)
  end

  it 'keeps who, when, which way, the terms and a digest of the mailbox, and has no place for an email, a name or a network address' do
    expect(described_class.column_names)
      .to contain_exactly('id', 'account_id', 'user_id', 'made_via', 'language', 'terms_version', 'terms_accepted_at', 'mailbox_digest',
                          'created_at')
    expect(record.created_at).to be_within(1.minute).of(Time.current)
  end

  it 'takes only the known ways, by the model and by the database' do
    %w[google email].each { |way| expect(described_class.new(account: account, made_via: way, language: 'en', **accepted)).to be_valid }
    expect(described_class.new(account: account, made_via: 'shopify', language: 'en', **accepted)).not_to be_valid
    record

    expect { written(made_via: 'shopify') }.to raise_error(ActiveRecord::StatementInvalid, /inclamo_website_accounts_made_via/)
  end

  it 'has the terms of everybody who signed up, and none of an account the operator made' do
    nobody = { terms_version: nil, terms_accepted_at: nil }
    expect(described_class.new(account: account, made_via: 'operator', language: 'en', **nobody)).to be_valid
    expect(described_class.new(account: account, made_via: 'operator', language: 'en', **accepted)).not_to be_valid
    [nobody, accepted.merge(terms_version: nil), accepted.merge(terms_accepted_at: nil)].each do |terms|
      expect(described_class.new(account: account, made_via: 'email', language: 'en', **terms)).not_to be_valid
    end
    record

    [nobody, { terms_version: nil }, { terms_accepted_at: nil }, { made_via: 'operator' }].each do |columns|
      expect { written(columns) }.to raise_error(ActiveRecord::StatementInvalid, /inclamo_website_accounts_terms/), columns.inspect
    end
  end

  it 'is one for an account, by the unique index alone' do
    record
    again = described_class.new(account: account, user: create(:user), made_via: 'google', language: 'en', **accepted)

    expect(again).to be_valid
    expect { again.save! }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'goes with its account, and stops no deletion of it' do
    record

    expect { Account.where(id: account.id).delete_all }.to change(described_class, :count).by(-1)
  end

  it 'stays without the user and their mailbox when they are deleted, and the account is still a website account' do
    row = record(mailbox_digest: Inclamo::Provisioning::Mailbox.digest(user.email))
    other = described_class.create!(account: create(:account), user: create(:user), made_via: 'google', language: 'uk', **accepted,
                                    mailbox_digest: 'of-another')

    user.destroy!

    expect(row.reload).to have_attributes(user_id: nil, account_id: account.id, made_via: 'google', terms_version: '2026-12', mailbox_digest: nil)
    expect(described_class.account?(account)).to be(true)
    expect(other.reload.mailbox_digest).to eq('of-another')
  end

  describe 'the account a mailbox has' do
    let(:user) { create(:user, email: 'na.me@gmail.com', account: account, role: :administrator) }

    def record_of(user, account)
      described_class.create!(account: account, user: user, made_via: 'google', language: 'en', **accepted,
                              mailbox_digest: Inclamo::Provisioning::Mailbox.digest(user.email))
    end

    it 'is found by every spelling of the address and by no other address' do
      row = record_of(user, account)

      %w[na.me@gmail.com name@gmail.com n.a.m.e+shop@gmail.com].each { |spelling| expect(described_class.of_mailbox(spelling)).to eq(row) }
      %w[names@gmail.com na.me@example.test].each { |other| expect(described_class.of_mailbox(other)).to be_nil }
    end

    it 'is none once the account was deleted' do
      record_of(user, account)
      # The job that takes the members out is still waiting.
      DeleteObjectJob.perform_now(account)

      expect(described_class.of_mailbox('name@gmail.com')).to be_nil
    end

    it 'is none once the user left the account, whoever is still in it' do
      record_of(user, account)
      create(:account_user, account: account, user: create(:user), role: :administrator)

      AccountUser.find_by!(account: account, user: user).destroy!

      expect(described_class.of_mailbox('name@gmail.com')).to be_nil
    end

    it 'is none once the user has an address of another mailbox' do
      record_of(user, account)

      user.update_columns(email: 'somebody@example.test', uid: 'somebody@example.test') # rubocop:disable Rails/SkipsModelValidations

      expect(described_class.of_mailbox('name@gmail.com')).to be_nil
    end

    it 'is the oldest of several that are still theirs' do
      record_of(user, account)
      second = create(:account)
      create(:account_user, account: second, user: user, role: :administrator)
      record_of(user, second)
      expect(described_class.of_mailbox('name@gmail.com').account_id).to eq(account.id)

      AccountUser.find_by!(account: account, user: user).destroy!

      expect(described_class.of_mailbox('name@gmail.com').account_id).to eq(second.id)
    end
  end
end
