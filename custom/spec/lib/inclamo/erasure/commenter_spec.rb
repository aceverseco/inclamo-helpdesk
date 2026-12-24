# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/meta_turn_stubs')

RSpec.describe Inclamo::Erasure::Commenter do
  let(:account) { create(:account) }
  let(:setup) { set_up_comments(create_page_inbox(account)) }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    take_comments(setup, *listed)
  end

  def listed
    [remote_comment('1001_1', permalink: 'https://www.facebook.com/example/posts/1?comment_id=1'),
     remote_comment('1001_2', by: MetaCommentStubs::STORE, text: 'Alice, it is 90 euros', parent_id: '1001_1', parent_author_id: MetaCommentStubs::ALICE.first),
     remote_comment('1001_3', by: ['5009', 'Alice'], text: 'A namesake')]
  end

  def thread_of(id)
    stored_comment(setup, id).thread
  end

  def kept
    ActiveRecord::Base.connection.select_values(<<~SQL.squish).join(' ')
      SELECT row_to_json(one)::text FROM inclamo_meta_comments one
      UNION ALL SELECT row_to_json(one)::text FROM inclamo_meta_comment_threads one
      UNION ALL SELECT row_to_json(one)::text FROM inclamo_meta_comment_actions one
      UNION ALL SELECT row_to_json(one)::text FROM inclamo_meta_comment_turns one
    SQL
  end

  it 'finds one person by the link to a comment, and everybody of a name beside the link to the post' do
    link = 'https://m.facebook.com/example/posts/1/?comment_id='
    encoded = Base64.strict_encode64('comment:1001_1')
    expect(described_class.find(link: "#{link}1")).to eq([thread_of('1001_1')])
    expect(described_class.find(link: "#{link}#{CGI.escape(encoded)}")).to eq([thread_of('1001_1')])
    expect(described_class.find(link: link.delete_suffix('?comment_id='), name: ' alice ')).to contain_exactly(thread_of('1001_1'), thread_of('1001_3'))
    expect(described_class.find(link: 'https://www.facebook.com/example/posts/2', name: 'Alice')).to be_empty
    expect(described_class.find(link: 'https://www.facebook.com/example/posts/1')).to be_empty
    expect(described_class.find(link: 'not a [link]')).to be_empty
  end

  it 'erases what the person wrote and was answered in every account, and nothing brings it back' do
    elsewhere = set_up_comments(create_page_inbox(create(:account)))
    take_comments(elsewhere, *listed)
    stored_comment(setup, '1001_1').actions.create!(kind: 'reply', operation_id: 'one', text: 'Alice, it is 90 euros', state: 'done')

    expect(described_class.erase(thread_of('1001_1'))).to eq(2)
    [setup, elsewhere].each { |one| take_comments(one, *listed) }

    expect(kept).not_to match(/How much|90 euros|"5001"|comment_id=1/)
    expect(kept.scan('A namesake').size).to eq(2)
    expect(setup.comments.order(:external_id).pluck(:external_id, :state)).to eq([%w[1001_1 deleted], %w[1001_2 deleted], %w[1001_3 visible]])
    expect(setup.threads.where.not(author_name: nil).pluck(:author_name)).to eq(['Alice'])
  end

  it 'erases what the AI has written to them, and nothing of it is sent any more' do
    connect_ai_agent(account, [])
    question = stored_comment(setup, '1001_1')
    ended = %w[sent rejected stale unknown].map { |state| ai_turn(question, state: state, text: 'Alice, it is 90 euros') }
    waiting = ai_turn(question, state: 'waiting', text: 'Alice, it is 90 euros', due_at: Time.current)
    namesake = ai_turn(stored_comment(setup, '1001_3'), text: 'It is for a namesake')

    described_class.erase(thread_of('1001_1'))

    expect(kept).not_to include('90 euros')
    expect(ended.map { |turn| turn.reload.state }).to eq(%w[sent rejected stale unknown])
    expect(waiting.reload).to have_attributes(state: 'cancelled', problem: 'comment_deleted', text: nil, due_at: nil)
    expect(namesake.reload).to have_attributes(state: 'draft', text: 'It is for a namesake')
  end

  it 'is a command that lists first and erases only when that is confirmed' do
    Rails.application.load_tasks unless Rake::Task.task_defined?('inclamo:erasure:commenter')
    run = lambda do |**env|
      Rake::Task['inclamo:erasure:commenter'].reenable
      with_modified_env(env) { Rake::Task['inclamo:erasure:commenter'].invoke }
    end
    id = thread_of('1001_1').id
    expect { run.call(LINK: 'https://www.facebook.com/example/posts/1?comment_id=1') }.to output(/\ATHREAD=#{id} account #{account.id}, facebook, Alice, /).to_stdout
    expect { run.call(THREAD: id.to_s) }.to raise_error(SystemExit).and output(/CONFIRM=yes/).to_stderr
    expect(stored_comment(setup, '1001_1')).not_to be_deleted
    expect { run.call(THREAD: id.to_s, CONFIRM: 'yes') }.to output(/\AErased: 1 thread/).to_stdout
    expect(stored_comment(setup, '1001_1')).to be_deleted
  end
end
