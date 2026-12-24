# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

RSpec.describe Inclamo::Meta::CommentActions do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }
  let(:setup) { set_up_comments(inbox) }
  let(:instagram) { set_up_comments(inbox, network: 'instagram') }
  let(:question) { taken('1001_1') }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
  end

  after { Current.reset }

  def taken(id, in_setup: setup, **)
    take_comments(in_setup, remote_comment(id, **))
    stored_comment(in_setup, id)
  end

  # As in a request of the account.
  def actions(comment = question, user: agent)
    Current.account = account
    described_class.new(comment, user: user, deadline: Inclamo::Meta::Deadline.new(12))
  end

  # The code of the refusal, or nil when there was none.
  def refusal
    yield
    nil
  rescue described_class::Refused => e
    e.code
  end

  def reply(text = 'Yes, in stock', operation = 'first', comment: question, user: agent, **)
    refusal { actions(comment, user: user).reply(text, operation, **) }
  end

  def stub_write(path, answer = { id: '1001_900' }, verb: :post, status: 200)
    stub_request(verb, at_meta(path)).to_return(status: status, body: answer.to_json)
  end

  def at_meta(path)
    /\A#{Regexp.escape("#{MetaStubs::GRAPH}/#{path}")}(?:\?|\z)/
  end

  def written(path, **params)
    a_request(:post, at_meta(path)).with(headers: with_token, body: hash_including(params.stringify_keys))
  end

  def with_token
    { 'Authorization' => "Bearer #{MetaStubs::PAGE_TOKEN}" }
  end

  def any_write
    a_request(:any, /graph\.facebook\.com/).with { |request| request.method != :get }
  end

  def row(operation = 'first')
    Inclamo::MetaCommentAction.find_by(operation_id: operation)
  end

  describe 'a reply' do
    it 'goes out once, stands in the thread and answers the question' do
      stub_write('1001_1/comments')

      expect(reply("  Так, є: https://shop.example.com/boots \n")).to be_nil

      expect(written('1001_1/comments', message: 'Так, є: https://shop.example.com/boots')).to have_been_made.once
      expect(row).to have_attributes(kind: 'reply', state: 'done', external_id: '1001_900', user: agent, comment: question, problem: nil)
      expect(stored_comment(setup, '1001_900')).to have_attributes(
        kind: 'store', state: 'visible', text: 'Так, є: https://shop.example.com/boots', parent_external_id: '1001_1', thread: question.thread
      )
      expect(question.reload.answered_at).to be_present
    end

    it 'has nothing to do with the chats: no message, no conversation, no job' do
      stub_write('1001_1/comments')
      question
      clear_enqueued_jobs
      chats = -> { [Message, Conversation, Contact, ContactInbox].map(&:count) }

      expect { reply }.not_to change(chats, :call)
      expect(row.state).to eq('done')
      expect(enqueued_jobs).to eq([])
    end

    it 'is refused for its text before Meta is asked anything' do
      texts = { '' => :text_empty, 'a' * 8001 => :text_too_long, 'Hi {{contact.name}}' => :text_variables,
                'Write to help@example.com' => :text_contact_details, 'Замовлення №1004 в дорозі' => :text_order }

      expect(texts.keys.index_with { |text| reply(text) }).to eq(texts)
      expect(meta_calls).not_to have_been_made
      expect(row).to be_nil
    end

    it 'goes out without the characters that no database takes' do
      stub_write('1001_1/comments')

      expect(reply("Yes,\u0000 in stock")).to be_nil
      expect(row.text).to eq('Yes, in stock')
      expect(reply("\u0000", 'second')).to eq(:text_empty)
    end

    it 'is out even when it could not be stored here' do
      stub_write('1001_1/comments')
      question
      allow(Inclamo::Meta::CommentIntake).to receive(:new).and_raise(ActiveRecord::StatementInvalid)

      expect(reply).to be_nil
      expect(row).to have_attributes(state: 'done', external_id: '1001_900')
    end
  end

  describe 'where a reply lands on Instagram' do
    let(:first_level) { taken('18001', in_setup: instagram, by: MetaCommentStubs::INSTAGRAM_BOB) }
    let(:nested) do
      first_level
      taken('18002', in_setup: instagram, by: MetaCommentStubs::INSTAGRAM_ALICE, parent_id: '18001', parent_author_id: MetaStubs::INSTAGRAM_ID)
    end

    it 'is under a first-level comment, as it is' do
      stub_write('18001/replies', { id: '18900' })

      expect(described_class.place(first_level)).to have_attributes(external_id: '18001', prefix: nil)
      expect(reply('Yes', comment: first_level)).to be_nil
      expect(written('18001/replies', message: 'Yes')).to have_been_made.once
    end

    it 'is beside a reply, with the name of its reader in front, in the thread of that reader' do
      stub_write('18001/replies', { id: '18900' })

      expect(described_class.place(nested)).to have_attributes(external_id: '18001', prefix: '@alice.a ')
      expect(reply('Yes', comment: nested)).to be_nil

      expect(written('18001/replies', message: '@alice.a Yes')).to have_been_made.once
      expect(stored_comment(instagram, '18900')).to have_attributes(thread: nested.thread, parent_external_id: '18001', text: '@alice.a Yes')
      expect([nested, first_level].map { |one| one.reload.answered_at.present? }).to eq([true, false])
    end

    it 'does not name the reader twice, and another name is not the name' do
      stub_write('18001/replies', { id: '18900' })

      expect(reply('Yes, @Alice.A.', comment: nested)).to be_nil
      expect(written('18001/replies', message: 'Yes, @Alice.A.')).to have_been_made.once

      expect(reply('Yes, @alice.anna', 'second', comment: nested)).to be_nil
      expect(written('18001/replies', message: '@alice.a Yes, @alice.anna')).to have_been_made.once
    end

    it 'counts the name as a part of the text' do
      stub_write('18001/replies', { id: '18900' })

      expect(reply('a' * 2191, comment: nested)).to be_nil
      expect(reply('a' * 2192, 'second', comment: nested)).to eq(:text_too_long)
    end

    it 'is refused under a hidden comment, which Instagram does not allow, until that one is shown again' do
      stub_write('18001/replies', { id: '18900' })
      first_level.update!(state: 'hidden')

      expect(nested.reload.state).to eq('visible')
      expect([reply('Yes', comment: nested), reply('Yes', 'second', comment: first_level)]).to eq([:under_hidden] * 2)
      expect(any_write).not_to have_been_made
      expect(row).to be_nil

      first_level.update!(state: 'visible')
      expect(reply('Yes', comment: nested)).to be_nil
    end

    it 'has no name to begin with while Meta does not say whose the comment is' do
      unnamed = taken('18003', in_setup: instagram, by: nil, parent_id: '18001')

      expect(described_class.place(unnamed)).to have_attributes(external_id: '18001', prefix: nil)
    end
  end

  describe 'the access at the moment of sending' do
    before { stub_write('1001_1/comments') }

    def nothing_sent
      expect(any_write).not_to have_been_made
      expect(row).to be_nil
    end

    it 'is asked of Meta anew, whatever is remembered' do
      channel = inbox.channel
      Inclamo::Meta::GrantsReader.read([channel])
      stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['pages_manage_engagement'])

      expect(reply).to eq(:permission_missing)
      nothing_sent
    end

    it 'has to have what Meta wants for answers' do
      stub_grants(answer: meta_fixture('page_token_dead'))
      expect(reply).to eq(:reconnect)

      stub_grants(answer: meta_error(2), status: 500)
      expect(reply).to eq(:meta_unavailable)
      nothing_sent
    end

    it 'is that of a member of the inbox, still when Meta has answered' do
      expect(reply(user: create(:user, account: account, role: :agent))).to eq(:not_found)

      stub_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: hash_including(input_token: MetaStubs::PAGE_TOKEN)).to_return do
        InboxMember.where(inbox: inbox, user: agent).delete_all
        { status: 200, body: token_answer.to_json }
      end
      expect(reply).to eq(:not_found)
      nothing_sent
    end

    it 'has the comment still there' do
      Inclamo::Meta::CommentIntake.new(setup).remove(question.external_id, at: Time.current)

      expect(reply(comment: question.reload)).to eq(:comment_deleted)
      expect(meta_calls).not_to have_been_made
    end
  end

  describe 'a refusal of Meta' do
    it 'is told as what it is, and nothing is stored as sent' do
      codes = { 190 => :reconnect, 200 => :permission_missing, 4 => :rate_limited, 100 => :meta_refused, 368 => :meta_refused }

      told = codes.keys.index_with do |code|
        stub_write('1001_1/comments', meta_error(code), status: 400)
        reply('Yes', "operation-#{code}")
      end

      expect(told).to eq(codes)
      expect(question.actions.order(:id).map { |one| [one.state, one.problem] })
        .to eq([%w[refused reconnect], %w[refused permission], %w[refused rate_limited], %w[refused unavailable], %w[refused unavailable]])
      expect(setup.comments.where(kind: 'store')).to be_empty
      expect(question.reload.answered_at).to be_nil
    end

    it 'does not stand in the way of the same reply once the reason is gone' do
      stub_write('1001_1/comments', meta_error(4), status: 400)
      expect(reply).to eq(:rate_limited)

      stub_write('1001_1/comments')
      expect(reply).to be_nil
      expect(question.actions.sole).to have_attributes(state: 'done', problem: nil)
    end

    it 'means a deleted comment only when Meta does not have the comment itself any more' do
      stub_write('1001_1/comments', meta_error(100, subcode: 33), status: 400)
      stub_meta('1001_1', { id: '1001_1' })
      expect(reply).to eq(:meta_refused)
      expect(question.reload).to have_attributes(state: 'visible', text: 'How much?')

      stub_gone('1001_1')
      expect(reply).to eq(:comment_deleted)
      expect(question.reload).to have_attributes(state: 'deleted', text: nil)
    end
  end

  describe 'a call Meta did not answer' do
    before do
      stub_request(:post, at_meta('1001_1/comments')).to_timeout
      under_the_post(facebook_comment('1001_1'))
    end

    # What Meta shows of the post when the first reply is looked for.
    def under_the_post(*comments)
      stub_meta("#{MetaStubs::PAGE_ID}_1001", facebook_post(comments: comments))
    end

    it 'is unknown, and never repeated by itself' do
      expect([reply, reply]).to eq([:outcome_unknown] * 2)

      expect(row.state).to eq('unknown')
      expect(question.reload.answered_at).to be_nil
      expect(any_write).to have_been_made.once
    end

    it 'holds the next reply until a person has looked' do
      reply
      expect(reply('Yes', 'second')).to eq(:outcome_unknown)
      expect(any_write).to have_been_made.once

      stub_write('1001_1/comments')
      expect(reply('Yes', 'second', again: true)).to be_nil
      expect(reply('And in brown', 'third')).to be_nil
      expect(question.actions.order(:id).pluck(:operation_id, :state)).to eq([%w[first unknown], %w[second done], %w[third done]])
    end

    it 'is looked for before one more goes out, and seen first when it is there' do
      reply
      question = facebook_comment('1001_1')
      under_the_post(facebook_comment('1001_900', by: MetaCommentStubs::STORE, text: 'Yes, in stock', at: Time.current, under: question), question)

      expect(reply('No, sold out', 'second', again: true)).to eq(:answered_meanwhile)
      expect(row).to have_attributes(state: 'done', external_id: '1001_900')
      expect(row('second')).to be_nil
      expect(any_write).to have_been_made.once

      stub_write('1001_1/comments', { id: '1001_901' })
      expect(reply('No, sold out', 'second', seen: stored_comment(setup, '1001_900').id)).to be_nil
    end

    it 'keeps one more back while Meta does not show the place where the first would stand' do
      reply
      stub_meta_error("#{MetaStubs::PAGE_ID}_1001", 2)

      expect(reply('Yes', 'second', again: true)).to eq(:outcome_unknown)
      expect(row('second')).to be_nil
      expect(any_write).to have_been_made.once
    end

    it 'holds it also after a repeat that Meta refused, and after the comment was hidden and shown' do
      reply
      stub_write('1001_1/comments', meta_error(4), status: 400)
      expect(reply('Yes', 'second', again: true)).to eq(:rate_limited)
      expect(reply('No, sold out', 'third')).to eq(:outcome_unknown)

      stub_write('1001_1', { success: true })
      actions.hide
      actions.show
      expect(reply('No, sold out', 'third')).to eq(:outcome_unknown)

      stub_write('1001_1/comments')
      expect(reply('No, sold out', 'third', again: true)).to be_nil
      expect(reply('And in brown', 'fourth')).to be_nil
    end

    it 'is settled by the reply itself when it turns up under the comment, and the next one may go out' do
      expect(reply).to eq(:outcome_unknown)

      take_comments(setup, remote_comment('1001_900', by: MetaCommentStubs::STORE, text: 'Yes, in stock', at: Time.current, parent_id: '1001_1',
                                                      parent_author_id: MetaCommentStubs::ALICE.first))
      expect(row).to have_attributes(state: 'done', external_id: '1001_900')
      expect(reply).to be_nil

      stub_write('1001_1/comments', { id: '1001_901' })
      expect(reply('And in brown', 'second')).to be_nil
      expect(any_write).to have_been_made.twice
    end

    it 'is one that failed at Meta or came back without the reply too' do
      stub_write('1001_1/comments', meta_error(1), status: 500)
      expect(reply).to eq(:outcome_unknown)

      stub_write('1001_1/comments', { success: true })
      expect(reply('Yes', 'second', again: true)).to eq(:outcome_unknown)
    end

    it 'is what Instagram calls a server error of its own' do
      comment = taken('18001', in_setup: instagram)
      stub_write('18001/replies', meta_error(-1, subcode: 2_207_001), status: 400)
      stub_write('18001', meta_error(-1, subcode: 2_207_001), status: 400)

      expect(reply(comment: comment)).to eq(:outcome_unknown)
      expect(reply('Yes', 'second', comment: comment)).to eq(:outcome_unknown)
      expect(refusal { actions(comment).hide }).to eq(:outcome_unknown)
      expect(comment.actions.order(:id).pluck(:kind, :state)).to eq([%w[reply unknown], %w[hide unknown]])
    end

    it 'holds neither the other comments nor hiding' do
      reply
      other = taken('1001_2')
      stub_write('1001_2/comments')
      stub_write('1001_1', { success: true })

      expect(reply(comment: other)).to be_nil
      expect(refusal { actions.hide }).to be_nil
    end

    it 'may have been cut off with its request: a minute later nobody is sending any more' do
      question.actions.create!(operation_id: 'first', kind: 'reply', text: 'Yes', user: agent)
      expect([reply, reply('Yes', 'second'), reply('Yes', 'second', again: true), refusal { actions.hide }]).to eq([:already_sending] * 4)

      travel(described_class::AT_WORK_FOR + 1.second) do
        expect([reply, reply('Yes', 'second')]).to eq([:outcome_unknown] * 2)
        stub_write('1001_1/comments')
        expect(reply('Yes', 'second', again: true)).to be_nil
      end
    end
  end

  describe 'a comment that a colleague has just answered' do
    let(:colleague) { create(:user, account: account, role: :agent) }

    before do
      create(:inbox_member, inbox: inbox, user: colleague)
      stub_write('1001_1/comments')
      reply('Yes, 99 EUR')
    end

    it 'gets no second reply from somebody who has not seen the first' do
      expect(reply('No, sold out', 'second', user: colleague, seen: 0)).to eq(:answered_meanwhile)
      expect(any_write).to have_been_made.once
      expect(row('second')).to be_nil
    end

    it 'gets it from whoever has seen it, and from a caller who does not say' do
      seen = stored_comment(setup, '1001_900').id
      stub_write('1001_1/comments', { id: '1001_901' })
      expect(reply('And in brown', 'second', user: colleague, seen: seen)).to be_nil

      stub_write('1001_1/comments', { id: '1001_902' })
      expect(reply('And in black', 'third', user: colleague)).to be_nil
    end

    it 'gets it when the first is deleted, and other shoppers are not held' do
      other = taken('1001_2', by: MetaCommentStubs::BOB)
      stub_write('1001_2/comments', { id: '1001_901' })
      expect(reply('Yes', 'second', comment: other, user: colleague, seen: 0)).to be_nil

      Inclamo::Meta::CommentIntake.new(setup).remove('1001_900', at: Time.current)
      stub_write('1001_1/comments', { id: '1001_902' })
      expect(reply('No, sold out', 'third', user: colleague, seen: 0)).to be_nil
    end
  end

  describe 'moderation' do
    let(:sibling) { taken('1001_2', text: 'Which sizes?') }

    before { sibling }

    it 'hides one comment and shows it again, and nothing is sent to anybody' do
      stub_write('1001_1', { success: true })

      expect(refusal { actions.hide }).to be_nil
      expect(written('1001_1', is_hidden: 'true')).to have_been_made.once
      expect([question, sibling].map { |one| one.reload.state }).to eq(%w[hidden visible])

      actions.show
      expect(written('1001_1', is_hidden: 'false')).to have_been_made.once
      expect(any_write).to have_been_made.twice
      expect(question.reload).to have_attributes(state: 'visible', answered_at: nil)
      expect(question.actions.order(:id).pluck(:kind, :state)).to eq([%w[hide done], %w[show done]])
    end

    it 'asks Instagram in its own words' do
      comment = taken('18001', in_setup: instagram)
      stub_write('18001', { success: true })

      actions(comment).hide
      actions(comment).show

      expect(written('18001', hide: 'true')).to have_been_made.once
      expect(written('18001', hide: 'false')).to have_been_made.once
    end

    it 'deletes one comment and keeps nothing of it' do
      stub_write('1001_1', { success: true }, verb: :delete)

      expect(refusal { actions.delete }).to be_nil

      expect(a_request(:delete, at_meta('1001_1')).with(headers: with_token)).to have_been_made.once
      expect([question, sibling].map { |one| one.reload.values_at(:state, :text) }).to eq([['deleted', nil], ['visible', 'Which sizes?']])
      expect(refusal { actions(question).delete }).to eq(:comment_deleted)
      expect(any_write).to have_been_made.once
    end

    it 'takes the replies under a comment of Instagram away with it' do
      comment = taken('18001', in_setup: instagram)
      under = taken('18002', in_setup: instagram, by: MetaCommentStubs::INSTAGRAM_BOB, parent_id: '18001')
      stub_write('18001', { success: true }, verb: :delete)

      actions(comment).delete

      expect(under.reload.state).to eq('deleted')
    end

    it 'leaves a comment as it is when Meta refuses or does not say' do
      stub_write('1001_1', meta_error(200), verb: :delete, status: 403)
      expect(refusal { actions.delete }).to eq(:permission_missing)

      stub_write('1001_1', { success: false })
      expect(refusal { actions.hide }).to eq(:outcome_unknown)

      expect(question.reload).to have_attributes(state: 'visible', text: 'How much?')
      expect(question.actions.order(:id).pluck(:kind, :state)).to eq([%w[delete refused], %w[hide unknown]])
    end
  end

  # Requests that arrive together, each with a database connection of its own:
  # outside the examples' transaction, and what they made is removed.
  describe 'at the same moment' do
    self.use_transactional_tests = false

    after do
      Inclamo::MetaCommentSource.where(account_id: account.id).delete_all
      InboxMember.where(inbox_id: inbox.id).delete_all
      Inbox.where(id: inbox.id).delete_all
      [WorkingHour, CannedResponse, Label, Channel::FacebookPage, NotificationSetting, AccountUser].each do |model|
        model.where(account_id: account.id).delete_all
      end
      AccessToken.where(owner: agent).delete_all
      Account.where(id: account.id).delete_all
      User.where(id: agent.id).delete_all
    end

    def together(*operations)
      question
      ready = Queue.new
      threads = operations.map do |operation|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            ready.pop
            reply('Yes', operation, comment: Inclamo::MetaComment.find(question.id))
          end
        end
      end
      operations.size.times { ready << :go }
      threads.map(&:value)
    end

    before do
      stub_request(:post, at_meta('1001_1/comments')).to_return do
        sleep 0.5
        { status: 200, body: { id: '1001_900' }.to_json }
      end
    end

    it 'sends one reply that arrives twice once, and says the same to whoever asks later' do
      expect(together('first', 'first')).to contain_exactly(nil, :already_sending)
      expect(reply('Yes')).to be_nil

      expect(any_write).to have_been_made.once
      expect(question.actions.sole.state).to eq('done')
      expect(setup.comments.where(kind: 'store').count).to eq(1)
    end

    it 'sees a reply that was finished while it was asking Meta itself, whatever its request has read before' do
      question
      asked = 0
      stub_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: hash_including(input_token: MetaStubs::PAGE_TOKEN)).to_return do
        together('first') if (asked += 1) == 1
        { status: 200, body: token_answer.to_json }
      end

      expect(ActiveRecord::Base.cache { reply('Yes') }).to be_nil

      expect([asked, question.actions.count]).to eq([2, 1])
      expect(any_write).to have_been_made.once
    end

    it 'lets one of two replies to a comment out' do
      expect(together('first', 'second')).to contain_exactly(nil, :already_sending)
      expect(any_write).to have_been_made.once
    end
  end
end
