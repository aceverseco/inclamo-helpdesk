# frozen_string_literal: true

# The AI agent in the comments (capability social-comments). Every text is made up.
FactoryBot.define do
  factory :inclamo_comment_agent, class: 'Inclamo::CommentAgent' do
    account
    enabled { true }
    agent_bot { association(:agent_bot, account: account) }
    changed_at { Time.current }
  end

  factory :inclamo_comment_mode, class: 'Inclamo::CommentMode' do
    account
    category { 'wants_to_buy' }
    mode { 'auto' }
    changed_at { Time.current }
  end

  factory :inclamo_comment_turn, class: 'Inclamo::CommentTurn' do
    comment factory: :inclamo_comment
    account { comment.account }
    state { 'finished' }
    begun_at { Time.current }
    due_at { 40.minutes.from_now }
  end

  # A public reply the agent proposed, waiting for a person; `:published` is on the platform.
  factory :inclamo_comment_proposal, class: 'Inclamo::CommentProposal' do
    comment factory: :inclamo_comment
    account { comment.account }
    comment_account { comment.comment_account }
    action { 'reply' }
    category { 'wants_to_buy' }
    language { 'en' }
    state { 'draft' }
    sequence(:proposed_text) { |n| "It is in stock, number #{n} of today." }
    text_digest { Inclamo::Comments::Agent::Pace.digest(proposed_text) if action == 'reply' }

    trait :published do
      state { 'done' }
      publish_at { Time.current }
    end
  end
end
