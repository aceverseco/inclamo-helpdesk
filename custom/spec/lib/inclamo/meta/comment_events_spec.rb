# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# Meta's notices of comments, from the row that is written to the comment.
RSpec.describe Inclamo::Meta::CommentEvents do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let!(:page) { set_up_comments(inbox) }
  let(:at) { MetaCommentStubs::WRITTEN_AT }
  let(:job) { Inclamo::Meta::CommentEventJob }
  let(:rows) { Inclamo::MetaCommentEvent.order(:id) }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
  end

  def entry(*changes, id: MetaStubs::PAGE_ID, **)
    JSON.parse(meta_entry(id, *changes, **).to_json)
  end

  def take(*entries, network: 'facebook')
    described_class.take(network, entries)
  end

  # Meta has the comment under its post and tells of it.
  def stub_comment(comment = facebook_comment('1001_1'))
    stub_meta(comment[:id], comment)
    stub_meta('100000000000001_1001', facebook_post)
  end

  def notify(comment_id = '1001_1', **)
    perform_enqueued_jobs(only: job) { take(entry(facebook_change(comment_id, **), at: at)) }
  end

  describe 'a notice' do
    it 'is written down without a word of the comment, and followed by a job that is given its id alone' do
      expect { take(entry(facebook_change('1001_1'), facebook_change('1001_2', verb: 'remove'))) }.to have_enqueued_job(job).twice

      expect(rows.map { |row| row.attributes.symbolize_keys.except(:id, :created_at, :updated_at) }).to eq(
        [{ network: 'facebook', source_id: MetaStubs::PAGE_ID, publication_id: '100000000000001_1001', comment_id: '1001_1', verb: 'written',
           sent_at: at, done_at: nil },
         { network: 'facebook', source_id: MetaStubs::PAGE_ID, publication_id: '100000000000001_1001', comment_id: '1001_2', verb: 'removed',
           sent_at: at, done_at: nil }]
      )
      expect(enqueued_jobs.select { |one| one['job_class'] == job.name }.pluck('arguments')).to eq(rows.ids.zip)
    end

    it 'has the words of Facebook in ours, and is none for whatever else a feed tells' do
      verbs = %w[add edit edited hide unhide remove delete]
      take(entry(*verbs.each_with_index.map { |verb, index| facebook_change("1001_#{index}", verb: verb) }))
      expect(rows.pluck(:verb)).to eq(%w[written changed changed changed changed removed removed])

      others = [facebook_change('1001_8', item: 'reaction'), facebook_change('1001_8', verb: 'block'), facebook_change(nil),
                facebook_change('1001_8').merge(field: 'mention'), { field: 'feed' }, 'feed']
      expect { take(entry(*others), 'nothing') }.not_to(change(rows, :count))
    end

    it 'is one however often it is repeated, and is followed again only while nobody has' do
      2.times { take(entry(facebook_change)) }
      expect(rows.count).to eq(1)
      expect(enqueued_jobs.count { |one| one['job_class'] == job.name }).to eq(2)

      rows.sole.update!(done_at: Time.current)
      expect { take(entry(facebook_change)) }.not_to have_enqueued_job
    end

    it 'leaves no trace where nobody receives comments of the source' do
      ignored = -> { expect { take(entry(facebook_change), entry(facebook_change, id: '9')) }.not_to have_enqueued_job }

      offering_comments(accounts: '', &ignored)
      expect { take(entry(facebook_change, id: '9')) }.not_to have_enqueued_job
      use_facebook_app(secret: nil)
      ignored.call
      Inclamo::MetaCommentSource.delete_all
      use_facebook_app
      ignored.call
      expect(rows.count).to eq(0)
    end

    it "is of Instagram's comments, and not of those of a live video" do
      set_up_comments(inbox, network: 'instagram')
      change = instagram_change('18')
      named_otherwise = { field: 'comments', value: change[:value].except(:id).merge(comment_id: '19') }
      sent = entry(change, named_otherwise, instagram_change('20', field: 'live_comments'), id: MetaStubs::INSTAGRAM_ID)

      take(sent.merge('time' => at.to_i * 1000), network: 'instagram')

      expect(rows.pluck(:network, :source_id, :publication_id, :comment_id, :verb, :sent_at)).to eq(
        [['instagram', MetaStubs::INSTAGRAM_ID, MetaCommentStubs::MEDIA, '18', 'written', at],
         ['instagram', MetaStubs::INSTAGRAM_ID, MetaCommentStubs::MEDIA, '19', 'written', at]]
      )
    end
  end

  describe 'following it' do
    it 'reads the comment from Meta and takes it in, once, whatever brings it again' do
      stub_comment
      stub_facebook_posts(facebook_post(comments: [facebook_comment('1001_1')]))

      notify
      take(entry(facebook_change, at: at + 1.second))
      perform_enqueued_jobs(only: job)
      Inclamo::Meta::CommentRefresh.call(page, force: true)

      expect(page.comments.sole).to have_attributes(external_id: '1001_1', text: 'How much?', kind: 'question', state: 'visible')
      expect(page.posts.sole).to have_attributes(publication_id: '100000000000001_1001', caption: 'Post 1001')
      expect(rows.pluck(:done_at)).to all(be_present)
    end

    it 'takes in a comment that is days old, and none from before the setup' do
      stub_comment
      travel_to(9.days.from_now) { notify }
      expect(page.comments.count).to eq(1)

      stub_comment(facebook_comment('1001_0', at: page.activated_at - 1.second))
      notify('1001_0')
      expect(page.comments.count).to eq(1)
    end

    it 'follows an edit and a deletion, and a late notice of the comment brings nothing back' do
      stub_comment
      notify
      stub_comment(facebook_comment('1001_1', text: 'And in blue?', hidden: true))
      notify(verb: 'edited')
      expect(page.comments.sole).to have_attributes(text: 'And in blue?', state: 'hidden')

      notify(verb: 'remove')
      notify(verb: 'unhide')
      expect(page.comments.sole).to have_attributes(state: 'deleted', text: nil)
    end

    it 'keeps a deletion that is known before the comment' do
      notify('1001_1', verb: 'remove')
      stub_comment
      notify('1001_1')

      expect(page.comments.sole).to have_attributes(state: 'deleted', thread: nil)
      expect(page.threads.count).to eq(0)
    end

    it 'has a comment that Meta does not find any more for deleted' do
      stub_comment
      notify
      stub_gone('1001_1')
      notify(verb: 'edited')

      expect(page.comments.sole).to be_deleted
      expect(rows.pluck(:done_at)).to all(be_present)
    end

    it 'keeps nothing of one that Meta does not show and nobody has read: it may only not be shown to this access' do
      stub_gone('1001_1')
      notify
      expect(page.comments.count).to eq(0)
      expect(rows.sole.done_at).to be_present

      stub_facebook_posts(facebook_post(comments: [facebook_comment('1001_1')]))
      Inclamo::Meta::CommentRefresh.call(page, force: true)
      expect(page.comments.waiting.pluck(:external_id)).to eq(['1001_1'])
    end

    it 'does nothing with a comment whose publication cannot be read' do
      stub_comment
      stub_gone('100000000000001_1001')
      notify

      expect(page.comments.count).to eq(0)
      expect(rows.sole.done_at).to be_present
    end

    it "reads it in each account with the account's own access, and gives nothing to one without" do
      other = set_up_comments(create_page_inbox(create(:account), token: 'other-token-for-specs'))
      third = set_up_comments(create_page_inbox(create(:account), token: 'third-token-for-specs'))
      stub_grants('other-token-for-specs')
      stub_grants('third-token-for-specs', scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)
      stub_comment

      notify

      expect([page, other, third].map { |setup| setup.comments.pluck(:external_id) }).to eq([['1001_1'], ['1001_1'], []])
      with_token = ->(token) { reads_of('1001_1').with(headers: { 'Authorization' => "Bearer #{token}" }) }
      expect(with_token.call(MetaStubs::PAGE_TOKEN)).to have_been_made.once
      expect(with_token.call('other-token-for-specs')).to have_been_made.once
      expect(with_token.call('third-token-for-specs')).not_to have_been_made
      expect(rows.sole.done_at).to be_present
    end

    it "takes the comment of one account in although Meta refuses it to another's token" do
      set_up_comments(create_page_inbox(create(:account), token: 'other-token-for-specs'))
      stub_grants('other-token-for-specs')
      stub_comment
      stub_request(:get, %r{/1001_1\?}).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })
                                       .to_return(status: 400, body: meta_error(200).to_json)

      notify

      expect(Inclamo::MetaComment.pluck(:meta_comment_source_id)).to eq([page.id])
      expect(rows.sole.done_at).to be_present
    end

    it 'takes it in for the other accounts when it cannot be written for one, and tries that one again' do
      other = set_up_comments(create_page_inbox(create(:account), token: 'other-token-for-specs'))
      stub_grants('other-token-for-specs')
      stub_comment
      broken = Inclamo::Meta::CommentIntake.new(page)
      allow(broken).to receive(:take).and_raise(ActiveRecord::StatementInvalid)
      allow(Inclamo::Meta::CommentIntake).to receive(:new).and_call_original
      allow(Inclamo::Meta::CommentIntake).to receive(:new).with(page).and_return(broken)
      take(entry(facebook_change))

      log = everything_logged { expect { job.perform_now(rows.sole.id) }.to have_enqueued_job(job) }

      expect(other.comments.pluck(:external_id)).to eq(['1001_1'])
      expect(rows.sole.done_at).to be_nil
      expect(log).to include("notice #{rows.sole.id} of a comment was not followed for #{page.source}. ActiveRecord::StatementInvalid")
    end

    it 'tries again when Meta is silent, and leaves the comment to the refresh in the end' do
      stub_comment
      stub_request(:get, %r{/1001_1\?}).to_return(status: 500, body: meta_error(2).to_json)
      take(entry(facebook_change))
      event = rows.sole

      expect { job.perform_now(event.id) }.to have_enqueued_job(job).with(event.id)
      expect(event.reload.done_at).to be_nil

      log = everything_logged { 8.times { perform_enqueued_jobs(only: job) } }
      expect(log).to include("notice #{event.id}; it is left to the refresh")
      expect(log).not_to match(/token-for-specs|How much|Alice/)

      stub_comment
      job.perform_now(event.id)
      expect(event.reload.done_at).to be_present
      expect(page.comments.count).to eq(1)
    end

    it 'tries again also when Meta did not say what the access allows' do
      stub_grants(answer: meta_error(2), status: 500)
      take(entry(facebook_change))

      expect { job.perform_now(rows.sole.id) }.to have_enqueued_job(job)
      expect(reads_of('1001_1')).not_to have_been_made
    end

    it "reads Instagram's comment with the one it answers" do
      instagram = set_up_comments(inbox, network: 'instagram')
      stub_meta('2', instagram_comment('2', by: MetaCommentStubs::INSTAGRAM_BOB, under: '1').merge(media: { id: MetaCommentStubs::MEDIA }))
      stub_meta('1', instagram_comment('1', by: MetaCommentStubs::INSTAGRAM_STORE, at: instagram.activated_at - 1.day))
      stub_meta(MetaCommentStubs::MEDIA, instagram_media)

      perform_enqueued_jobs(only: job) { take(entry(instagram_change('2'), id: MetaStubs::INSTAGRAM_ID, at: at), network: 'instagram') }

      expect(instagram.comments.sole).to have_attributes(external_id: '2', kind: 'question')
      expect(page.comments.count).to eq(0)
    end

    it 'has nothing to do for an event that is done or cleared away' do
      take(entry(facebook_change))
      rows.sole.update!(done_at: Time.current)

      expect { [rows.sole.id, 0].each { |id| job.perform_now(id) } }.not_to raise_error
      expect(meta_calls).not_to have_been_made
    end
  end
end
