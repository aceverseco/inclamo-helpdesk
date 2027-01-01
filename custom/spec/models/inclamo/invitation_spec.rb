# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')
require Rails.root.join('custom/db/migrate/20261229220000_create_inclamo_invitations')

# How long an invitation is kept, and with whom it goes.
RSpec.describe Inclamo::Invitation, type: :request do
  include_context 'with invitations'

  let(:account) { create(:account) }
  let(:admin) { member(account, 'boss@example.test', role: :administrator) }
  let(:sam) { member(create(:account), 'sam@example.test') }
  let!(:invitation) { described_class.ask(account: account, inviter: admin, email: sam.email, name: 'Sam') }

  it 'keeps nothing that opens the page' do
    invitation.attributes.each_value { |value| expect(invitation.link).not_to include(value.to_s) if value.to_s.length > 5 }

    signed = Base64.urlsafe_encode64(JSON.generate(invitation.nonce), padding: false)
    expect(described_class.of_link(invitation.link.split('/').last)).to eq(invitation)
    [invitation.nonce, signed, "#{signed}--#{'0' * 64}"].each { |secret| expect(described_class.of_link(secret)).to be_nil }
  end

  it 'is removed when it is too old to be answered' do
    travel 7.days - 1.minute
    Inclamo::ProvisioningEventsCleanupJob.perform_now
    expect(described_class.all).to contain_exactly(invitation)

    travel 2.minutes
    Inclamo::ProvisioningEventsCleanupJob.perform_now
    expect(described_class.count).to eq(0)
  end

  it 'goes with the account' do
    DeleteObjectJob.perform_now(account)

    expect(described_class.count).to eq(0)
  end

  it 'goes with the user of the address, and with whoever invited' do
    sam.destroy!
    expect(described_class.count).to eq(0)

    described_class.ask(account: account, inviter: admin, email: 'new@example.test')
    admin.destroy!
    expect(described_class.count).to eq(0)
  end

  it 'takes an address as people write it, and has one row for an account and an address' do
    travel 1.hour + 1.second
    described_class.ask(account: account, inviter: admin, email: ' Sam@Example.Test ', role: :administrator)

    expect(described_class.sole).to have_attributes(email: 'sam@example.test', role: 'administrator', name: nil)
  end

  # A new image may run before its migrations; the example's transaction gives
  # the table back.
  it 'keeps nobody from coming and going while its table is not made yet' do
    ActiveRecord::Migration.suppress_messages { CreateInclamoInvitations.new.migrate(:down) }

    kai = member(account, 'kai@example.test')
    expect(AccountUser.exists?(account: account, user: kai)).to be(true)
    account.account_users.find_by!(user: kai).destroy!
    sam.destroy!
    expect(User.where(email: [kai.email, sam.email])).to contain_exactly(kai)
  end
end
