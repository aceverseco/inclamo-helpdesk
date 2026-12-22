# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# Where a comment's ids live in Chatwoot.
RSpec.describe Inclamo::Comments::Mapping do
  include MetaCommentsStubs

  let(:account) { create(:account) }
  let(:direct_inbox) { connect_page(account) }
  let(:comment_account) { create(:inclamo_comment_account, account: account, name: 'Example Store', direct_inbox: direct_inbox) }

  describe 'the inbox' do
    it "is an API inbox named after the account, with the members of the Page's inbox" do
      member = create(:user, account: account)
      direct_inbox.add_members([member.id])

      inbox = described_class.create_inbox!(comment_account)

      expect(inbox).to have_attributes(name: 'Comments · Example Store', channel_type: 'Channel::Api', members: [member])
      expect(inbox.channel).to have_attributes(hmac_mandatory: true, webhook_url: be_blank, additional_attributes: { 'inclamo_channel' => 'facebook_comment' })
      expect(comment_account.reload.inbox).to eq(inbox)
    end

    it "is named in the account's language" do
      account.update!(locale: 'uk')

      expect(described_class.create_inbox!(comment_account).name).to eq('Коментарі · Example Store')
    end

    it 'is told from every other inbox by its account of comments, not by an attribute' do
      inbox = described_class.create_inbox!(comment_account)
      other = create(:channel_api, account: account, additional_attributes: { 'inclamo_channel' => 'facebook_comment' }).inbox

      expect([inbox, other, direct_inbox, nil].map { |one| described_class.comments_inbox?(one) }).to eq([true, false, false, false])
      expect(described_class.account_for(inbox)).to eq(comment_account)
      expect(described_class.account_for(other)).to be_nil
    end
  end

  describe 'the thread of a commenter' do
    let(:post) { create(:inclamo_comment_post, comment_account: comment_account) }

    before { described_class.create_inbox!(comment_account) }

    def thread(author_id: '5000000000000001', on: post, name: 'Jamie Example')
      described_class.find_or_create_thread!(on, author_id: author_id, author_name: name)
    end

    it 'is made once, with a contact and a conversation of its channel' do
      made = thread

      expect(thread(name: 'Another name')).to eq(made)
      expect(made.conversation).to have_attributes(inbox_id: comment_account.inbox_id, custom_attributes: { 'inclamo_channel' => 'facebook_comment' })
      expect(made.conversation.contact.name).to eq('Jamie Example')
      expect(made.contact_inbox.source_id).to eq('5000000000000001')
      expect(described_class.thread_for(made.conversation)).to eq(made)
      expect(described_class.comment_conversation?(made.conversation)).to be(true)
    end

    it 'has a conversation of its own per post and one contact' do
      first = thread
      second = thread(on: create(:inclamo_comment_post, comment_account: comment_account))

      expect(second.conversation).not_to eq(first.conversation)
      expect(second.contact_inbox).to eq(first.contact_inbox)
    end

    it "takes the contact the Page's inbox knows by the same id" do
      known = create(:contact, account: account, name: 'Known in Messenger')
      ContactInbox.create!(contact: known, inbox: direct_inbox, source_id: '5000000000000001')

      expect(thread.conversation.contact).to eq(known)
    end

    it 'names a commenter without a name, and gets a new conversation after the old one is deleted' do
      made = thread(name: ' ')
      expect(made.conversation.contact.name).to eq('Facebook commenter')

      made.conversation.destroy!
      expect(thread.reload.conversation).to be_present
      expect(Inclamo::CommentThread.count).to eq(1)
    end

    it 'refuses an id that is none, and an account without an inbox' do
      expect { thread(author_id: '') }.to raise_error(ArgumentError)
      comment_account.update!(inbox: nil)
      expect { thread(on: Inclamo::CommentPost.find(post.id)) }.to raise_error(ArgumentError)
    end
  end

  describe 'a message' do
    let(:thread) { create(:inclamo_comment_thread) }
    let(:conversation) { thread.conversation }

    def comment_with_message(**attributes)
      comment = create(:inclamo_comment, thread: thread, **attributes)
      message = create(:message, account: comment.account, inbox: conversation.inbox, conversation: conversation, content: comment.text,
                                 **described_class.comment_message_attributes(comment))
      comment.update!(message: message)
      comment
    end

    def answer(**attributes)
      create(:message, account: thread.account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, content: 'Yes', **attributes)
    end

    it 'is known as a comment by the comment, whatever its attributes say' do
      comment = comment_with_message

      expect(described_class.comment_for(comment.message)).to eq(comment)
      expect(comment.message).to have_attributes(source_id: comment.external_id, content_attributes: include('inclamo_comment_id' => comment.id))
      expect(described_class.comment_for(answer(content_attributes: { inclamo_comment_id: comment.id }))).to be_nil
    end

    it 'answers the comment chosen in the thread, else the last one' do
      first = comment_with_message(written_at: 2.hours.ago)
      last = comment_with_message(written_at: 1.hour.ago)

      expect(described_class.answered_comment(answer)).to eq(last)
      expect(described_class.answered_comment(answer(content_attributes: { in_reply_to: first.message_id }))).to eq(first)
      # A message that is no comment of this thread.
      elsewhere = create(:inclamo_comment, message: create(:message, account: thread.account))
      expect(described_class.answered_comment(answer(content_attributes: { in_reply_to: elsewhere.message_id }))).to eq(last)
    end

    it 'names its action' do
      comment = comment_with_message
      message = answer
      action = Inclamo::CommentAction.begin!(comment: comment, kind: 'public_reply', message: message, content: 'Yes')

      expect(described_class.action_for(message)).to eq(action)
      expect(described_class.action_message_attributes(action)).to eq('inclamo_comment_id' => comment.id, 'inclamo_comment_action_id' => action.id)
    end
  end

  it "names the comments' conversation in the direct one, beside what is there" do
    thread = create(:inclamo_comment_thread)
    direct = create(:conversation, account: thread.account, additional_attributes: { 'type' => 'instagram_direct_message' })

    described_class.link_direct_conversation!(direct, thread)

    expect(direct.reload.additional_attributes).to eq('type' => 'instagram_direct_message', 'inclamo_comment_conversation' => thread.conversation.display_id)
  end
end
