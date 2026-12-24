# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')

# What a member of the inbox makes of the AI agent's drafts, and what that says
# about automatic replies (docs/behavior/social-comments/agent.md).
RSpec.describe "The AI agent's drafts" do
  include_context 'with the AI agent in the comments'

  let(:colleague) { create(:user, account: account, role: :agent).tap { |user| create(:inbox_member, inbox: store.inbox, user: user) } }
  let(:draft) { proposals.last }
  let(:reply) { conversation.messages.outgoing.last }

  def drafted(action = :reply, **more)
    expect(proposes(action, category: 'product_question', **more)).to include('outcome' => 'draft')
    finishes(more[:comment] || comment)
  end

  def decide(what, proposal = draft, user: agent, **params)
    section(:post, "drafts/#{proposal.id}/#{what}", user: user, **params)
  end

  describe 'the list' do
    before { drafted }

    it 'shows those that wait to the members of the inbox' do
      listed = section(:get, 'drafts')

      expect(listed['page']).to eq('has_more' => false, 'cursor' => nil)
      expect(listed['drafts'].first).to include(
        'id' => draft.id, 'state' => 'draft', 'action' => 'reply', 'category' => 'product_question', 'language' => 'en', 'platform' => 'facebook',
        'comment_id' => comment.id, 'message_id' => comment.message_id, 'conversation_id' => conversation.display_id, 'text' => 'It is 49 pounds and in stock.',
        'marker' => '(AI assistant)', 'refusal' => nil, 'author_name' => 'Jamie Example', 'post' => { 'id' => commented_post.id, 'caption' => 'Our new desk lamp' },
        'comment' => include('text' => comment.text, 'attachment_type' => nil)
      )
      expect(section(:get, 'drafts', user: administrator)['drafts'].size).to eq(1)

      stranger = create(:user, account: account, role: :agent)
      expect(section(:get, 'drafts', user: stranger)['drafts']).to be_empty
      expect(decide('send', user: stranger)).not_to include('state')
      expect(response).to have_http_status(:not_found)
    end

    it 'comes in pages, the oldest first' do
      stub_const('Api::V1::Accounts::Inclamo::CommentDraftsController::PAGE', 1)
      earlier = draft
      later = create(:inclamo_comment_proposal, comment: create(:inclamo_comment, thread: another_thread))

      first = section(:get, 'drafts')
      expect(first).to include('drafts' => [include('id' => earlier.id)], 'page' => { 'has_more' => true, 'cursor' => earlier.id.to_s })
      expect(section(:get, 'drafts', after: first['page']['cursor'])['drafts'].pluck('id')).to eq([later.id])
    end

    it 'says in the conversation what the agent did and what waits' do
      told = section(:get, "conversations/#{conversation.display_id}/agent")

      expect(told['turn']).to include('comment_id' => comment.id, 'state' => 'finished', 'result' => 'open')
      expect(told['proposals'].map { |one| one.values_at('id', 'state') }).to eq([[draft.id, 'draft']])
    end
  end

  describe 'sending' do
    before { stub_publishing }

    it 'publishes a draft as it was, with the marker, as the person, and resolves the conversation' do
      drafted

      expect(decide('send')).to include('state' => 'taken', 'edited' => false, 'decided_by' => { 'id' => agent.id, 'name' => agent.name })
      publish_waiting

      expect(published_texts).to eq(['It is 49 pounds and in stock. (AI assistant)'])
      expect(reply).to have_attributes(sender: agent, status: 'sent')
      expect(reply.content_attributes).to include('inclamo_comment' => { 'action_id' => draft.id.to_s, 'from_draft' => true, 'conversation_id' => conversation.display_id }, 'in_reply_to' => comment.message_id)
      expect(draft.reload).to be_done
      expect(conversation.reload).to be_resolved
      expect(section(:get, 'drafts')['drafts']).to be_empty
    end

    it 'ends an edited draft with the marker in the language of the comment' do
      drafted(:reply, language: 'uk', text: 'Так, є в наявності.')

      expect(decide('send', text: 'Так, є в наявності, 49 фунтів. (AI assistant)')).to include('state' => 'taken', 'edited' => true)
      publish_waiting

      expect(published_texts).to eq(['Так, є в наявності, 49 фунтів. (ШІ-асистент)'])
      expect(draft.reload).to have_attributes(edited: true, sent_text: 'Так, є в наявності, 49 фунтів.', proposed_text: 'Так, є в наявності.')
    end

    it 'leaves a reply a person typed without a marker, and takes the draft off' do
      drafted
      message = written('We have it in the shop')
      answer(message)

      expect(published_texts).to eq(['We have it in the shop'])
      expect(message.reload.content_attributes).not_to include('inclamo_comment')
      expect(draft.reload).to have_attributes(state: 'rejected', reason: 'answered', decided_by: agent)
      expect(section(:get, 'drafts')['drafts']).to be_empty
    end

    it 'publishes an edited text as it was read when it was checked, with its marker' do
      drafted
      expect(decide('send', text: 'Your order **10045** is on its way')['error']).to eq('order_number_in_text')

      expect(decide('send', text: "Yes, it is *in stock*.\n```")).to include('state' => 'taken', 'sent_text' => 'Yes, it is in stock.')
      publish_waiting
      expect(published_texts).to eq(['Yes, it is in stock. (AI assistant)'])
    end

    it 'publishes a draft under its own comment, whatever the message says of what it answers' do
      later = comes('And the shade?', at: 1.minute.from_now)
      stub_publishing(later, id: '18000000000099998')
      drafted
      decide('send')
      reply.update!(content_attributes: reply.content_attributes.except('in_reply_to'))
      publish_waiting

      expect(comment.reload.reply_external_id).to be_present
      expect(later.reload.reply_external_id).to be_nil
    end

    it 'refuses an edited text that holds an address, a contact or an order number' do
      drafted
      { 'Look at www.example.com' => 'link_in_text', 'Call 020 7946 0000' => 'contact_in_text', 'Order 10045 is on its way' => 'order_number_in_text', ' ' => 'text_missing' }
        .each { |text, code| expect(decide('send', text: text)['error']).to eq(code), text }
      expect(draft.reload).to be_draft
    end

    it 'is done once, whoever is second' do
      drafted
      decide('send')

      expect(decide('send', user: colleague)).to include('error' => 'draft_decided', 'message' => 'Somebody has decided about this draft already.')
      expect(response).to have_http_status(:conflict)
      expect(decide('reject', user: colleague)['error']).to eq('draft_decided')
      publish_waiting
      expect(published.size).to eq(1)
    end

    it 'keeps the conversation open when the platform refuses, and resolves it after a Retry that works' do
      stub_graph(:post, "#{comment.external_id}/comments", graph_error(100, message: 'Not here'), status: 400)
      drafted
      decide('send')
      publish_waiting

      expect(draft.reload).to have_attributes(state: 'failed')
      expect(reply).to be_failed
      expect(conversation.reload).to be_open

      stub_publishing
      answer(reply)
      expect(draft.reload).to be_done
      expect(conversation.reload).to be_resolved
    end

    it 'waits for the other drafts and for a later comment before it resolves' do
      stub_private_messages
      proposes(:private_message, category: 'product_question')
      drafted
      decide('send')
      publish_waiting
      expect(conversation.reload).to be_open

      later = comes('And the shade?')
      expect(Inclamo::CommentTurn.exists?(comment: later)).to be(false)
      expect(decide('send', proposals.first)).to include('state' => 'done')
      expect(conversation.reload).to be_open
    end
  end

  describe 'a private message, a hide or a like' do
    it 'is sent by the person and opened by the introduction' do
      stub_private_messages
      drafted(:private_message)

      expect(decide('send', text: 'Write to us here, please.')).to include('state' => 'done', 'edited' => true)

      expect(sent_texts).to eq(["I am the AI assistant of Example Store.\n\nWrite to us here, please."])
      expect(comment.reload.direct_message).to have_attributes(sender: agent)
      expect(comment.direct_message.conversation).not_to eq(conversation)
      expect(comment.direct_message.content_attributes['inclamo_comment'])
        .to eq('action_id' => draft.id.to_s, 'from_draft' => true, 'conversation_id' => conversation.display_id)
      expect(Inclamo::CommentAction.last).to have_attributes(user: agent, kind: 'private_message')
      expect(conversation.reload).to be_resolved
    end

    describe 'and what the agent hears of it' do
      let(:told) { enqueued_jobs.select { |job| job['job_class'] == 'AgentBots::WebhookJob' }.map { |job| ActiveJob::Arguments.deserialize(job['arguments']) } }
      let(:events) { told.select { |_url, payload| payload[:event] == 'inclamo_comment_draft_sent' } }
      let(:mark) { { 'action_id' => draft.id.to_s, 'from_draft' => true, 'conversation_id' => conversation.display_id } }

      before do
        stub_private_messages
        drafted(:private_message)
      end

      it "is an event of its own, though the direct inbox is not the agent's" do
        expect(connection.covers?(page_inbox.id)).to be(false)
        decide('send', text: 'Write to us here, please.')

        url, payload, type, options = events.sole
        expect([url, type]).to eq([bot.outgoing_url, :agent_bot_webhook])
        expect(options).to include(secret: bot.secret, delivery_id: be_present)
        expect(payload).to eq(event: 'inclamo_comment_draft_sent', account: { id: account.id, name: account.name }, comment_id: comment.id.to_s,
                              conversation: { id: conversation.display_id, inbox_id: store.inbox_id }, action: 'private_message', inclamo_comment: mark)
        expect(told.map { |_url, sent| sent.dig(:inbox, :id) }).not_to include(page_inbox.id)
      end

      it "is the same when the platform's echo wrote the message first" do
        person = create(:contact_inbox, inbox: page_inbox, contact: conversation.contact, source_id: commenter_id)
        direct = create(:conversation, account: account, inbox: page_inbox, contact: person.contact, contact_inbox: person)
        echo = create(:message, account: account, inbox: page_inbox, conversation: direct, message_type: :outgoing, sender: nil, source_id: 'm_private_1',
                                content: 'Please write to us here.', content_attributes: { external_echo: true })
        decide('send')

        expect(comment.reload.direct_message).to eq(echo)
        expect(echo.reload.content_attributes['inclamo_comment']).to eq(mark)
        expect(events.sole.second[:inclamo_comment]).to eq(mark)
      end

      it 'is nothing while the message was refused, or nobody knows whether it was sent' do
        stub_graph(:post, "#{MetaCommentsStubs::PAGE_ID}/messages", graph_error(10_903), status: 400)
        decide('send')
        stub_graph_silence(:post, "#{MetaCommentsStubs::PAGE_ID}/messages")
        decide('send')

        expect(events).to be_empty
      end
    end

    describe 'and the room for its words' do
      def room
        section(:get, 'drafts')['drafts'].first.values_at('text_limit', 'text_unit')
      end

      it "is the platform's limit without the introduction" do
        stub_private_messages
        drafted(:private_message)
        limit, unit = room
        expect([limit, unit]).to eq([2_000 - "I am the AI assistant of Example Store.\n\n".length, 'characters'])

        expect(decide('send', text: 'a' * (limit + 1))['error']).to eq('text_too_long')
        expect(decide('send', text: 'a' * limit)).to include('state' => 'done')
        expect(sent_texts.sole.length).to eq(2_000)
      end

      it "leaves out a product's title, price and address too" do
        stub_lamp
        stub_private_messages
        confirm_lamp
        drafted(:send_product)
        limit, = room

        expect(decide('send', text: 'a' * (limit + 1))['error']).to eq('text_too_long')
        expect(decide('send', text: 'a' * limit)).to include('state' => 'done')
        # The address is counted with the longest id an action may have.
        expect(sent_texts.sole.length).to be_between(1_980, 2_000)
      end

      it 'is not said where the platform names no limit, or the draft has no words' do
        drafted
        expect(room).to eq([nil, nil])

        in_mode('spam', 'draft')
        proposals.delete_all
        proposes(:hide, comment: comes('Buy followers', of: another_thread), category: 'spam')
        expect(room).to eq([nil, nil])
      end
    end

    it "takes a person's words into a product's message that had none" do
      stub_lamp
      stub_private_messages
      confirm_lamp
      drafted(:send_product, text: nil)

      expect(decide('send', text: 'See www.example.com')['error']).to eq('link_in_text')
      expect(decide('send', text: 'We can hold it for you until Friday.')).to include('state' => 'done', 'edited' => true, 'sent_text' => 'We can hold it for you until Friday.')
      expect(sent_texts.first).to start_with("I am the AI assistant of Example Store.\n\nWe can hold it for you until Friday.\n\nDesk lamp, £49.00")
    end

    it 'takes no words for a hide or a like' do
      drafted(:like, text: nil)

      expect(decide('send', text: 'Thank you!')['error']).to eq('text_not_taken')
      expect(draft.reload).to be_draft
    end

    it 'waits on when the platform refuses it, and never twice when nobody knows' do
      drafted(:private_message)
      stub_graph(:post, "#{MetaCommentsStubs::PAGE_ID}/messages", graph_error(10_903, message: 'This user cannot reply'), status: 400)
      expect(decide('send')).to include('error' => 'platform_refused', 'reason' => 'This user cannot reply')
      expect(draft.reload).to have_attributes(state: 'draft', decided_by: nil)

      stub_graph_silence(:post, "#{MetaCommentsStubs::PAGE_ID}/messages")
      expect(decide('send')['error']).to eq('outcome_unknown')
      expect(draft.reload).to be_unknown
      expect(decide('send')['error']).to eq('draft_decided')
      expect(conversation.reload).to be_open
    end

    it 'hides the comment when a person agrees' do
      in_mode('spam', 'draft')
      stub_hiding
      proposes(:hide, category: 'spam')
      finishes

      expect(decide('send')).to include('state' => 'done')
      expect(comment.reload).to be_hidden
      expect(conversation.reload).to be_resolved
    end
  end

  describe 'rejecting' do
    it 'publishes nothing and resolves the conversation' do
      drafted

      expect(decide('reject')).to include('state' => 'rejected', 'decided_by' => include('id' => agent.id))
      expect(conversation.reload).to be_resolved
      expect(conversation.messages.outgoing).to be_empty
    end
  end

  describe 'a comment that changed meanwhile' do
    before { drafted }

    it 'takes the draft and its words with it when its author deleted it' do
      comment.deleted_by_author!

      expect(draft.reload).to have_attributes(state: 'withdrawn', reason: 'comment_deleted', proposed_text: nil)
      expect(section(:get, 'drafts')['drafts']).to be_empty
      expect(decide('send')['error']).to eq('comment_deleted')
      expect(conversation.reload).to be_resolved
    end

    it 'cannot be answered while it is hidden, and can once it is shown again' do
      comment.update!(state: 'hidden')
      expect(section(:get, 'drafts')['drafts'].first['refusal']).to include('code' => 'comment_hidden')
      expect(decide('send')['error']).to eq('comment_hidden')
      expect(draft.reload).to be_draft

      comment.update!(state: 'visible')
      expect(decide('send')).to include('state' => 'taken')
    end

    it 'takes its drafts and its turn along with the conversation' do
      conversation.destroy!

      expect(draft.reload).to have_attributes(state: 'withdrawn', reason: 'comment_deleted', proposed_text: nil)
      Inclamo::Comments::Mapping.find_or_create_thread!(commented_post, author_id: commenter_id)
      expect(section(:get, 'drafts')['drafts']).to be_empty
      expect(decide('send', text: 'Yes, we have it.')['error']).to eq('comment_deleted')
      expect(Inclamo::CommentTurn.waiting).to be_empty
    end

    it "takes the agent's notes about it along when its author deleted it" do
      earlier = create(:message, account: account, inbox: store.inbox, conversation: conversation, message_type: :outgoing, private: true, sender: bot,
                                 content: 'About something else', created_at: comment.created_at - 1.hour)
      notes = [bot, agent].map do |sender|
        create(:message, account: account, inbox: store.inbox, conversation: conversation, message_type: :outgoing, private: true, sender: sender,
                         content: 'Jamie asks how much the lamp is')
      end

      comment.deleted_by_author!

      expect([earlier, *notes].map { |note| note.reload.content }).to eq(['About something else', 'Comment deleted', 'Jamie asks how much the lamp is'])
      expect(notes.first.content_attributes['deleted']).to be(true)
    end
  end

  describe "a comment whose message was deleted in the helpdesk" do
    it 'takes the draft, the words of it and the notes with it' do
      drafted
      note = create(:message, account: account, inbox: store.inbox, conversation: conversation, message_type: :outgoing, private: true, sender: bot,
                              content: 'Jamie asks how much the lamp is')

      delete "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{comment.message_id}", headers: administrator.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(comment.reload).to have_attributes(state: 'visible', text: nil)
      expect(draft.reload).to have_attributes(state: 'withdrawn', reason: 'comment_deleted', proposed_text: nil)
      expect(note.reload).to have_attributes(content: 'Comment deleted', content_attributes: include('deleted' => true))
      expect(section(:get, 'drafts')['drafts']).to be_empty
    end

    it "ends the agent's turn, and an automatic reply on its way does not leave" do
      in_mode('wants_to_buy', 'auto', automatic_replies: true)
      stub_publishing
      proposes(:reply)

      comment.message_deleted!
      publish_waiting

      expect(turn).to be_finished
      expect(published).to be_empty
      expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'comment_deleted', proposed_text: nil)
    end
  end

  it "goes with a deleted contact, its words and the comment's turn too" do
    drafted

    perform_enqueued_jobs(only: [ActiveRecord::DestroyAssociationAsyncJob, DeleteObjectJob]) { conversation.contact.destroy! }

    expect(proposals).to be_empty
    expect(turn).to be_nil
    expect(comment.reload).to have_attributes(thread_id: nil, text: nil)
  end

  describe 'whose published reply got no answer' do
    it 'is not known to be out until it is found, also while the helpdesk looks again by itself' do
      drafted
      stub_graph_silence(:post, "#{comment.external_id}/comments")
      decide('send')
      publish_waiting
      expect(draft.reload).to have_attributes(state: 'unknown', reason: 'outcome_unknown')

      stub_graph(:get, "#{comment.external_id}/comments", { data: [] })
      expect(answer(reply).external_error).to include('looks again in two minutes by itself')
      expect(draft.reload).to have_attributes(state: 'unknown', reason: 'outcome_unknown')

      travel 121.seconds
      stub_publishing
      expect(answer(reply)).to be_sent
      expect(draft.reload).to be_done
      expect(conversation.reload).to be_resolved
    end
  end

  describe 'automatic replies' do
    def decided(count, category: 'wants_to_buy', **attributes)
      create_list(:inclamo_comment_proposal, count, :published, comment: comment, action: 'reply', category: category, decided_by: agent, decided_at: 1.hour.ago, publish_at: 2.hours.ago,
                                                                **attributes)
    end

    def offered(category = 'wants_to_buy')
      section(:get, 'agent')['modes'].find { |mode| mode['category'] == category }
    end

    # One proposal of a kind per comment is a rule of the agent's, not of what is counted here.
    before { ActiveRecord::Base.connection.remove_index(:inclamo_comment_proposals, name: 'index_inclamo_comment_proposals_once') }

    it 'are offered once 48 of the last 50 drafts were sent without an edit, and stay off until an administrator turns them on' do
      decided(3, edited: true, decided_at: 2.days.ago)
      decided(48)
      decided(1, edited: true)
      expect(offered).to include('drafts' => { 'decided' => 50, 'unedited' => 48, 'needed' => 50 }, 'automatic_replies_offered' => true, 'automatic_replies' => false)

      expect(section(:put, 'agent/modes/wants_to_buy', automatic_replies: true)['error']).to eq('forbidden')
      section(:put, 'agent/modes/wants_to_buy', user: administrator, automatic_replies: true)
      expect(offered).to include('mode' => 'auto', 'automatic_replies' => true, 'automatic_replies_offered' => false, 'changed_by' => include('id' => administrator.id))
      expect(proposes(:reply, comment: comes('How much?', of: another_thread))).to include('outcome' => 'done')
    end

    it 'are not offered below that, nor before fifty drafts, and a rejected one counts against them' do
      decided(49)
      create(:inclamo_comment_proposal, comment: comment, category: 'wants_to_buy')
      create(:inclamo_comment_proposal, comment: comment, category: 'wants_to_buy', state: 'withdrawn')
      expect(offered).to include('drafts' => include('decided' => 49), 'automatic_replies_offered' => false)
      expect(section(:put, 'agent/modes/wants_to_buy', user: administrator, automatic_replies: true)['error']).to eq('not_earned')

      create_list(:inclamo_comment_proposal, 3, comment: comment, category: 'wants_to_buy', state: 'rejected', decided_by: agent, decided_at: Time.current)
      expect(offered).to include('drafts' => include('decided' => 50, 'unedited' => 47), 'automatic_replies_offered' => false)
      expect(offered('product_question')).to include('drafts' => include('decided' => 0))
    end
  end
end
