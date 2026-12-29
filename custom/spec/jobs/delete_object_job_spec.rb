# frozen_string_literal: true

require 'rails_helper'

# Chatwoot's deletion of an account, an inbox, a conversation or a contact that
# has rows in the overlay's tables that hold it back (Custom::DeleteObjectJob,
# Custom::Concerns::Contact), and of a user such a row names. The tables are the
# erasure's own list: one added to it without a row here fails.
RSpec.describe DeleteObjectJob, type: :job do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let!(:conversation) { create(:conversation, account: account) }
  let(:holding) { Inclamo::Erasure::References.holding_account }

  def rows(table, of = account)
    connection = ActiveRecord::Base.connection
    connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(table)} WHERE account_id = #{Integer(of.id)}")
  end

  # One row more of the account in the table: of its conversation, where the
  # table names one or its contact's inbox, or of the one given.
  def hold_back(table, conversation = self.conversation)
    before = rows(table)
    {
      'inclamo_setup_states' => -> { Inclamo::SetupState.create!(account: account, completed_at: Time.current) },
      'inclamo_ai_policies' => -> { Inclamo::AiPolicy.create!(account: account, action: 'cancel', mode: 'propose') },
      'inclamo_ai_proposals' => lambda {
        Inclamo::AiProposal.insert!({ account_id: account.id, conversation_id: conversation.id,
                                      agent_bot_id: create(:agent_bot, account: account).id, request_id: "request-#{conversation.id}",
                                      request_digest: 'digest', review_digest: 'digest', action: 'cancel', payload: '{}',
                                      expires_at: 1.day.from_now })
      },
      'inclamo_ai_identity_verifications' => lambda {
        Inclamo::AiIdentityVerification.create!(account: account, contact_inbox: conversation.contact_inbox, user: user,
                                                customer_id: 'gid://shopify/Customer/1', identity_digest: 'digest')
      }
    }.fetch(table).call
    expect(rows(table)).to eq(before + 1), "no row of the account in #{table}"
  end

  Inclamo::Erasure::References.holding_account.each do |table|
    it "deletes an account with a row in #{table}, whole" do
      hold_back(table)

      described_class.perform_now(account)

      expect(Account.exists?(account.id)).to be(false)
      expect([rows(table), Conversation.where(account_id: account.id).count, Inbox.where(account_id: account.id).count]).to eq([0, 0, 0])
    end
  end

  it 'removes all of them before anything of the account is destroyed, and none of another account' do
    other = create(:account)
    Inclamo::SetupState.create!(account: other)
    Inclamo::AiPolicy.create!(account: other, action: 'cancel', mode: 'propose')
    holding.each { |table| hold_back(table) }
    job = described_class.new(account)
    left = nil
    allow(job).to receive(:purge_heavy_associations).and_wrap_original do |original, *arguments|
      left = [holding.sum { |table| rows(table) }, account.conversations.count]
      original.call(*arguments)
    end

    job.perform_now

    expect(left).to eq([0, 1])
    expect(Account.where(id: [account.id, other.id]).pluck(:id)).to eq([other.id])
    expect(%w[inclamo_setup_states inclamo_ai_policies].map { |table| rows(table, other) }).to eq([1, 1])
  end

  it 'leaves the rows of an account of which only a conversation is deleted' do
    hold_back('inclamo_setup_states')

    described_class.perform_now(conversation)

    expect(Conversation.exists?(conversation.id)).to be(false)
    expect(Account.exists?(account.id)).to be(true)
    expect(rows('inclamo_setup_states')).to eq(1)
  end

  # Who verified a shopper is no part of what the verification is bound to
  # (docs/ai-connector.md): it holds without the person.
  it 'deletes the user who verified a shopper, who stays verified' do
    hold_back('inclamo_ai_identity_verifications')
    verified = -> { Inclamo::AiIdentityVerification.pick(:contact_inbox_id, :customer_id, :user_id) }
    expect(verified.call).to eq([conversation.contact_inbox_id, 'gid://shopify/Customer/1', user.id])

    described_class.perform_now(user)

    expect(User.exists?(user.id)).to be(false)
    expect(verified.call).to eq([conversation.contact_inbox_id, 'gid://shopify/Customer/1', nil])
  end

  # What stays of the account is as it was, with the rows about it.
  describe 'of a conversation or an inbox, the account staying' do
    let(:inbox) { conversation.inbox }
    let(:beside) { create(:conversation, account: account, inbox: inbox) }
    let(:elsewhere) { create(:conversation, account: account) }
    let(:about_a_conversation) { %w[inclamo_ai_proposals inclamo_ai_identity_verifications] }

    # The conversations and the contacts' inboxes that rows are about.
    def named
      [Inclamo::AiProposal.order(:id).pluck(:conversation_id), Inclamo::AiIdentityVerification.order(:id).pluck(:contact_inbox_id)]
    end

    it 'deletes a conversation the AI proposed an action in' do
      [conversation, beside].each { |one| hold_back('inclamo_ai_proposals', one) }

      described_class.perform_now(conversation)

      expect(Conversation.where(account_id: account.id)).to contain_exactly(beside)
      expect(named).to eq([[beside.id], []])
    end

    it 'keeps who a shopper was found to be, which holds for their other conversations' do
      hold_back('inclamo_ai_identity_verifications')

      described_class.perform_now(conversation)

      expect(Conversation.exists?(conversation.id)).to be(false)
      expect(named).to eq([[], [conversation.contact_inbox_id]])
    end

    it 'deletes an inbox with proposals of the AI in its conversations, whole' do
      [conversation, beside, elsewhere].each { |one| hold_back('inclamo_ai_proposals', one) }

      described_class.perform_now(inbox)

      expect(Inbox.where(id: [inbox.id, elsewhere.inbox_id])).to contain_exactly(elsewhere.inbox)
      expect(Conversation.where(account_id: account.id)).to contain_exactly(elsewhere)
      expect(named).to eq([[elsewhere.id], []])
    end

    it 'deletes an inbox with shoppers who were found to be who they say, whole' do
      [conversation, beside, elsewhere].each { |one| hold_back('inclamo_ai_identity_verifications', one) }

      described_class.perform_now(inbox)

      expect(Inbox.where(id: [inbox.id, elsewhere.inbox_id])).to contain_exactly(elsewhere.inbox)
      expect(ContactInbox.where(inbox_id: inbox.id)).to be_empty
      expect(named).to eq([[], [elsewhere.contact_inbox_id]])
    end

    # An administrator's deletion of a contact is no job of its own: the
    # conversations and the contact's inboxes go by jobs of the database's own.
    it 'deletes a contact the AI proposed an action for and whom somebody verified, whole' do
      [conversation, elsewhere].product(about_a_conversation) { |one, table| hold_back(table, one) }

      perform_enqueued_jobs(only: ActiveRecord::DestroyAssociationAsyncJob) { conversation.contact.destroy! }

      expect(Contact.where(account_id: account.id)).to contain_exactly(elsewhere.contact)
      expect(Conversation.where(account_id: account.id)).to contain_exactly(elsewhere)
      expect(ContactInbox.where(contact_id: conversation.contact_id)).to be_empty
      expect(named).to eq([[elsewhere.id], [elsewhere.contact_inbox_id]])
    end

    it 'keeps what was proposed and verified for a contact that is merged into another' do
      about_a_conversation.each { |table| hold_back(table) }
      merge = ContactMergeAction.new(account: account, base_contact: elsewhere.contact, mergee_contact: conversation.contact)

      perform_enqueued_jobs(only: ActiveRecord::DestroyAssociationAsyncJob) { merge.perform }

      expect(named).to eq([[conversation.id], [conversation.contact_inbox_id]])
    end

    it 'removes those of an inbox before anything of it is destroyed' do
      [conversation, beside].product(about_a_conversation) { |one, table| hold_back(table, one) }
      job = described_class.new(inbox)
      left = nil
      allow(job).to receive(:purge_heavy_associations).and_wrap_original do |original, *arguments|
        left = [named, inbox.conversations.count, inbox.contact_inboxes.count]
        original.call(*arguments)
      end

      job.perform_now

      expect(left).to eq([[[], []], 2, 2])
      expect(Inbox.exists?(inbox.id)).to be(false)
    end
  end
end
