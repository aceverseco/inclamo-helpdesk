# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/late_reply_helpers')

# What happens to a message on its way to Meta, whoever made it.
RSpec.describe Inclamo::Meta::LateReplies do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox_for(account) }
  let(:employee) { create(:user, account: account, role: :agent) }
  let(:switch) { nil }

  around do |example|
    with_modified_env(ENABLE_MESSENGER_CHANNEL_HUMAN_AGENT: switch) { freeze_time { example.run } }
  end

  before do
    GlobalConfig.clear_cache
    watch_meta
  end

  after { GlobalConfig.clear_cache }

  def text(reason)
    I18n.t("inclamo.meta_replies.#{reason}")
  end

  def dispatch(message, listed: true)
    approving(*(listed ? [account] : [])) { SendReplyJob.perform_now(message.id) }
    message.reload
  end

  def expect_failed(message, reason)
    expect(message).to be_failed
    expect(message.external_error).to eq(text(reason))
    expect(sent).to be_empty
  end

  %i[messenger instagram].each do |network|
    context "with #{network}" do
      let(:late) { create_chat(inbox, wrote_at: 2.days.ago, network: network) }
      let(:recent) { create_chat(inbox, wrote_at: 23.hours.ago, network: network) }

      it 'sends a late reply a person typed with the tag Meta asks for, every part of it' do
        message = build(:message, :with_attachment, account: account, inbox: inbox, conversation: late, message_type: :outgoing, sender: employee,
                                                    additional_attributes: { described_class::MARK => true })
        message.save!

        expect(dispatch(message)).to be_sent
        expect(message.source_id).to be_present
        expect(sent.size).to eq(2)
        expect(sent).to all(include(LateReplyHelpers::TAG))
        expect(sent).to all(include(recipient: { id: late.contact_inbox.source_id }))
      end

      it 'sends within 24 hours as before, without the tag, whoever wrote' do
        replies = [create_reply(recent, typed: true, sender: employee), create_reply(recent, sender: create(:agent_bot, account: account)),
                   create_reply(recent, message_type: :template)]

        expect(replies.map { |reply| dispatch(reply) }).to all(be_sent)
        expect(sent.size).to eq(3)
        sent.each { |payload| expect(payload).not_to include(:tag) }
        expect(sent.pluck(:messaging_type).uniq).to eq(network == :messenger ? ['RESPONSE'] : [nil])
      end

      it 'fails a late message nobody typed, with the reason, and does not call Meta' do
        [{ sender: employee }, { sender: create(:agent_bot, account: account) }, { message_type: :template }].each do |made|
          expect_failed(dispatch(create_reply(late, **made)), 'typed_only')
        end
      end

      it 'fails a typed reply when the approval went or seven days passed since it was typed' do
        expect_failed(dispatch(create_reply(late, typed: true, sender: employee), listed: false), 'not_approved')

        reply = create_reply(late, typed: true, sender: employee)
        travel 5.days
        expect_failed(dispatch(reply), 'too_late')
      end

      it 'fails a message to somebody who never wrote' do
        expect_failed(dispatch(create_reply(create_chat(inbox, network: network), typed: true, sender: employee)), 'never_wrote')
      end

      context "with Chatwoot's switch on for the installation" do
        let(:switch) { 'true' }

        it 'lets an account that is not listed send for 24 hours only, and never with the tag' do
          expect_failed(dispatch(create_reply(late, typed: true, sender: employee), listed: false), 'not_approved')
          expect(dispatch(create_reply(recent, typed: true, sender: employee), listed: false)).to be_sent
          expect(sent.sole).not_to include(:tag)
        end

        it 'does not send what merely carries the name of an employee' do
          expect_failed(dispatch(create_reply(late, sender: employee)), 'typed_only')
        end
      end
    end
  end

  it 'does not send what came from the network itself, or a note' do
    late = create_chat(inbox, wrote_at: 2.days.ago)
    echo = dispatch(create_reply(late, source_id: 'mid.from-the-page'))
    note = dispatch(create_reply(late, private: true, sender: employee))

    expect([echo, note]).to all(be_sent)
    expect(sent).to be_empty
  end

  describe 'messages the helpdesk makes by itself' do
    let(:late) { create_chat(inbox, wrote_at: 2.days.ago) }

    def last_reply
      late.messages.outgoing.last
    end

    it 'stores the message of a macro an employee runs, also while the same employee sends a reply, and fails it with the reason' do
      macro = create(:macro, account: account, created_by: employee, updated_by: employee,
                             actions: [{ 'action_name' => 'send_message', 'action_params' => ['A word from a macro'] }])
      described_class.typing(ActionController::Parameters.new) do
        approving(account) { Macros::ExecutionService.new(macro, late, employee).perform }
      end

      expect(last_reply).to have_attributes(content: 'A word from a macro', sender: employee)
      expect_failed(dispatch(last_reply), 'typed_only')
    end

    it 'does the same with an automation rule' do
      rule = create(:automation_rule, account: account, actions: [{ 'action_name' => 'send_message', 'action_params' => ['A word from a rule'] }])
      approving(account) { AutomationRules::ActionService.new(rule, account, late).perform }

      expect(last_reply.content).to eq('A word from a rule')
      expect_failed(dispatch(last_reply), 'typed_only')
    end

    it 'does the same with the reply of the AI agent' do
      late.update!(status: :pending)
      bot = create(:agent_bot, account: account)
      reply = approving(account) { Inclamo::Ai::ProtectedReply.new(conversation: late, bot: bot, content: 'A word from the AI').perform }

      expect_failed(dispatch(reply), 'typed_only')
    end
  end

  describe 'whether a conversation can be answered' do
    let(:late) { create_chat(inbox, wrote_at: 2.days.ago) }
    let(:recent) { create_chat(inbox, wrote_at: 23.hours.ago) }

    def answers(chat)
      [chat.can_reply?, Conversations::MessageWindowService.new(chat).can_reply?]
    end

    it 'tells the composer yes for a late reply, and whatever sends by itself no' do
      approving(account) do
        expect(answers(late)).to eq([true, false])
        expect(answers(recent)).to eq([true, true])
        expect(answers(create_chat(inbox, wrote_at: 8.days.ago))).to eq([false, false])
      end
      expect(answers(late)).to eq([false, false])
    end

    context "with Chatwoot's switches on" do
      let(:switch) { 'true' }

      it 'does not let them open a Page for seven days, and leaves Instagram connected by itself alone' do
        with_modified_env(ENABLE_INSTAGRAM_CHANNEL_HUMAN_AGENT: 'true') do
          direct = create(:conversation, account: account, inbox: create(:channel_instagram, account: account).inbox)
          shopper_writes(direct, 2.days.ago)

          expect(answers(late)).to eq([false, false])
          expect(answers(direct)).to eq([true, true])
        end
      end
    end

    it 'keeps the satisfaction survey and the message of an automatic closing within 24 hours' do
      inbox.update!(csat_survey_enabled: true)
      account.update!(auto_resolve_message: 'We close this conversation')

      approving(account) do
        [late, recent].each do |chat|
          chat.update!(status: :resolved)
          CsatSurveyService.new(conversation: chat).perform
          MessageTemplates::Template::AutoResolve.new(conversation: chat).perform
        end
      end

      expect(late.messages.template).to be_empty
      expect(recent.messages.template.map(&:content_type)).to include('input_csat', 'text')
    end
  end
end
