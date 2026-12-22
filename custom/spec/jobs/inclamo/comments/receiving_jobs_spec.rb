# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The jobs that bring comments in: the one behind the webhooks, and the two of
# the polls.
RSpec.describe 'The jobs that receive comments' do # rubocop:disable RSpec/DescribeClass
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:account) { create(:account) }
  let!(:comment_account) do
    create(:inclamo_comment_account, account: account, external_id: page_id, direct_inbox: connect_page(account)).tap do |record|
      Inclamo::Comments::Mapping.create_inbox!(record)
    end
  end

  around { |example| with_comments_on { example.run } }

  def change(id, text: 'How much?', from: '5000000000000001')
    { 'field' => 'feed', 'value' => { 'item' => 'comment', 'verb' => 'add', 'comment_id' => id, 'post_id' => "#{page_id}_10", 'message' => text,
                                      'from' => { 'id' => from, 'name' => 'Jamie Example' }, 'created_time' => 1.minute.ago.to_i } }
  end

  def entry(*changes)
    { 'id' => page_id, 'time' => Time.current.to_i, 'changes' => changes }
  end

  describe Inclamo::Comments::EventsJob do
    before { stub_graph(:get, "#{page_id}_10", { id: "#{page_id}_10", message: 'Lamp', created_time: 1.hour.ago.iso8601 }) }

    it 'takes a comment from the address of the webhook to its conversation' do
      body = { object: 'page', entry: [entry(change('10_1'))] }.to_json
      signature = "sha1=#{OpenSSL::HMAC.hexdigest('SHA1', MetaCommentsStubs::META_APP_SECRET, body)}"

      perform_enqueued_jobs(only: described_class) do
        Rack::MockRequest.new(Rails.application).post('/bot', input: body, 'CONTENT_TYPE' => 'application/json', 'HTTP_X_HUB_SIGNATURE' => signature)
      end

      expect(Inclamo::Comment.known('facebook', '10_1').message).to have_attributes(content: 'How much?', inbox_id: comment_account.inbox_id)
    end

    it 'tries only what could not be taken again, later and later, and leaves it to the polls in the end' do
      allow(Inclamo::Comments::Mapping).to receive(:find_or_create_thread!).and_wrap_original do |original, *args, **more|
        raise ActiveRecord::Deadlocked, 'DETAIL: My address is 1 Example Road' if more[:author_id] == '5000000000000002'

        original.call(*args, **more)
      end
      failing = change('10_2', text: 'My address is 1 Example Road', from: '5000000000000002')
      allow(Rails.logger).to receive(:warn)
      allow(Rails.logger).to receive(:error)

      described_class.perform_now('facebook', [entry(change('10_1'), failing)])
      again = enqueued_jobs.select { |job| job['job_class'] == described_class.name }.sole
      expect(again['arguments'].last).to eq(2)
      expect(again['arguments'].second.sole['changes'].map { |one| one['value']['comment_id'] }).to eq(['10_2'])
      expect(again[:at]).to be_within(2).of(3.seconds.from_now.to_f)
      expect(Inclamo::Comment.pluck(:external_id)).to eq(['10_1'])

      expect { described_class.perform_now('facebook', [entry(failing)], described_class::ATTEMPTS) }.not_to have_enqueued_job(described_class)
      expect(Rails.logger).to have_received(:warn).with(/was not taken: ActiveRecord::Deadlocked\z/).twice
      expect(Rails.logger).to have_received(:error).with('[inclamo comments] 1 facebook events were not taken after 8 attempts')
      expect(Rails.logger).not_to have_received(:warn).with(/Example Road/)
    end

    it 'never lets a failure out to Sidekiq, which prints the arguments' do
      allow(Inclamo::Comments::Receiving::Webhook).to receive(:new).and_raise(ActiveRecord::ConnectionNotEstablished)

      expect { described_class.perform_now('facebook', [entry(change('10_1'))]) }.not_to raise_error
      expect(described_class).to have_been_enqueued
    end

    it 'counts what comes after the platform was switched off' do
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) { described_class.perform_now('facebook', [entry(change('10_1'))]) }

      expect(comment_account.reload.dropped_events).to eq(1)
      expect(Inclamo::Comment.count).to eq(0)
    end
  end

  describe Inclamo::Comments::PollJob do
    let!(:instagram) do
      create(:inclamo_comment_account, :instagram, account: account, direct_inbox: comment_account.direct_inbox).tap do |record|
        Inclamo::Comments::Mapping.create_inbox!(record)
      end
    end

    # The accounts a run starts readings of, when both were read so long ago.
    def due_after(time, **env)
      Inclamo::CommentAccount.update_all(comments_read_at: time&.ago) # rubocop:disable Rails/SkipsModelValidations
      clear_enqueued_jobs
      with_comments_on(**env) { described_class.perform_now }
      enqueued_jobs.select { |job| job['job_class'] == 'Inclamo::Comments::PollAccountJob' }.map { |job| job['arguments'].first }
    end

    it "starts the readings that are due by their platform's step: ten minutes, and five for Instagram until Meta grants its events" do
      expect(due_after(nil)).to contain_exactly(comment_account.id, instagram.id)
      expect(due_after(10.minutes - 3.seconds)).to contain_exactly(comment_account.id, instagram.id)

      trial = { INCLAMO_COMMENTS_TRIAL_ACCOUNTS: account.id.to_s }
      expect(due_after(5.minutes - 3.seconds)).to be_empty
      expect(due_after(5.minutes - 3.seconds, **trial)).to eq([instagram.id])
      expect(due_after(2.minutes, **trial)).to be_empty
    end

    it 'starts none for a platform that is off, an account switched off or stopped, or outside the list' do
      expect(due_after(1.hour, INCLAMO_COMMENTS_FACEBOOK: nil)).to eq([instagram.id])
      expect(due_after(1.hour, INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0')).to be_empty
      comment_account.update!(enabled: false)
      instagram.update!(stopped_reason: 'page_sign_in')
      expect(due_after(1.hour)).to be_empty
    end
  end

  describe Inclamo::Comments::PollAccountJob do
    let(:poll) { instance_double(Inclamo::Comments::Receiving::Poll, call: true) }

    before { allow(Inclamo::Comments::Receiving::Poll).to receive(:new).and_return(poll) }

    it 'reads an account that is received, one reading at a time' do
      allow(poll).to receive(:call) { described_class.perform_now(comment_account.id) }

      2.times { described_class.perform_now(comment_account.id) }

      expect(poll).to have_received(:call).twice
    end

    it 'reads none that was switched off or deleted since' do
      comment_account.update!(enabled: false)

      [comment_account.id, 0].each { |id| described_class.perform_now(id) }

      expect(poll).not_to have_received(:call)
    end

    it "counts a failure of the helpdesk's own as one of the account, by its class only" do
      allow(poll).to receive(:call).and_raise(ActiveRecord::StatementInvalid, 'My address is 1 Example Road')
      allow(Rails.logger).to receive(:error)

      2.times { described_class.perform_now(comment_account.id) }

      expect(comment_account.reload).to have_attributes(read_error: 'not_saved', unread_since: be_present)
      expect(Rails.logger).to have_received(:error).with(/was not read: ActiveRecord::StatementInvalid\z/).twice
    end
  end
end
