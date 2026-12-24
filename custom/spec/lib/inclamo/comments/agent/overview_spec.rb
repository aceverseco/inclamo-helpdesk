# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')

# What the calls about the agent answer, held against their schemas in
# custom/swagger/inclamo.yml.
RSpec.describe Inclamo::Comments::Agent::Overview, type: :request do
  include_context 'with the AI agent in the comments'

  let(:schemas) { YAML.load_file(Rails.root.join('custom/swagger/inclamo.yml')).dig('components', 'schemas') }

  def fields_of(schema)
    schemas.fetch(schema).fetch('properties').keys
  end

  it 'has the fields its description has' do
    stop = Inclamo::Comments::Agent::Stops.limited!('replies_post', store: store, post: commented_post, ends_at: 1.hour.from_now)
    proposal = create(:inclamo_comment_proposal, comment: comment)
    settings = described_class.settings(account).as_json

    expect(settings.keys).to match_array(fields_of('CommentAgent'))
    expect(settings['modes'].pluck('category')).to eq(schemas.fetch('CommentCategory').fetch('enum'))
    expect(settings['modes'].first.keys).to match_array(schemas.dig('CommentAgent', 'properties', 'modes', 'items', 'properties').keys)
    expect(described_class.stop(stop).as_json.keys).to match_array(fields_of('CommentAgentStop'))
    expect(described_class.proposal(proposal).as_json.keys).to match_array(fields_of('CommentProposal'))
    expect(Inclamo::CommentProposal::STATES).to match_array(schemas.dig('CommentProposal', 'properties', 'state', 'enum'))
    expect(Inclamo::CommentAgentStop::KINDS).to match_array(schemas.dig('CommentAgentStop', 'properties', 'kind', 'enum'))
  end

  it 'answers the agent with the fields its description has' do
    stub_lamp
    confirm_lamp
    body = agent_calls(:get)

    expect(body.keys).to match_array(fields_of('AiComment'))
    %w[post comment allowed].each { |part| expect(body[part].keys).to match_array(schemas.dig('AiComment', 'properties', part, 'properties').keys) }
    expect(body['thread'].first.keys).to match_array(schemas.dig('AiComment', 'properties', 'thread', 'items', 'properties').keys)
    expect(body['post']['product'].keys).to match_array(fields_of('AiCommentProduct'))
  end
end
