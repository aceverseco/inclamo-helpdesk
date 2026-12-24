# frozen_string_literal: true

# What the calls about published posts and Reels (capability
# meta-post-bindings) and about their comments (capability
# meta-comment-access) have in common: a member works only with the sources of
# the inboxes assigned to them at the moment of the call, and a refusal has a
# code and words. A source or a publication that is someone else's, lost or
# made up gets one and the same answer, before anything else is said.
module Api::V1::Accounts::Inclamo::MetaAnswers
  extend ActiveSupport::Concern

  # Ends the request with a refusal, wherever in it the reason is found.
  # `facts` are answered beside the code and the words.
  class Refused < StandardError
    attr_reader :code, :http_status, :facts

    def initialize(code, http_status, facts = {})
      super(code.to_s)
      @code = code
      @http_status = http_status
      @facts = facts
    end
  end

  included do
    # Not rescue_from: by then Chatwoot has reset the locale and the account.
    around_action :answer_refusals
  end

  private

  def answer_refusals
    yield
  rescue Refused => e
    render json: { error: e.code, message: refusal_words(e.code), **e.facts }, status: e.http_status
  end

  def refuse!(code, http_status = :unprocessable_entity, **facts)
    raise Refused.new(code, http_status, facts)
  end

  def refusal_words(code)
    I18n.t("inclamo.meta_publications.errors.#{code}")
  end

  def sources
    @sources ||= ::Inclamo::Meta::Source.visible_to(Current.user)
  end

  def chosen_source
    sources.find { |source| source.id == params[:source] } || refuse!(:source_not_found, :not_found)
  end
end
