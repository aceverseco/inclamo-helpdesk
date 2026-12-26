# frozen_string_literal: true

# Comments under the posts and Reels of the account's Facebook Pages and
# Instagram accounts (capability meta-comment-access): what Meta allows for
# each, taking a new login for it, setting them up, and changing what happens
# when the AI has no answer. For administrators, in the accounts the
# installation offers them to. Where it has the AI off for comments, nothing
# about the AI can be chosen. No answer holds a token.
class Api::V1::Accounts::Inclamo::MetaCommentsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaAnswers
  include ::Inclamo::RequireAdministrator

  # Seconds for all the calls to Meta of a request that changes something: in
  # production the web server ends a request after 15.
  TIME_LIMIT = 12

  # One copy of the parameters is enough: see take_login.
  wrap_parameters false
  prepend_before_action :take_login, only: [:access]
  require_administrator 'inclamo.meta_comments.errors.forbidden'
  before_action :refuse_unless_offered
  before_action :chosen_source, except: [:index]
  around_action :answer_silence, only: [:access]

  # GET .../meta/comments?fresh=1
  def index
    page = ::Inclamo::Meta::CommentSources.new(Current.account.id, sources, fresh: params[:fresh].to_s == '1')
    render json: { app: ::Inclamo::Meta.app_token.present?, receiver: ::Inclamo::Meta::Comments.receiver_ready?, ai: ai?, sources: page.call }
  end

  # POST .../meta/comments { source, modes: { product_question, link_request }, no_answer: 'staff' }
  # The last step of the wizard; nothing before it reaches the helpdesk.
  def create
    choice = { modes: chosen_modes, no_answer: chosen_no_answer(unsaid: 'staff') }
    refuse!(:ai_not_offered) unless ai? || choice == ::Inclamo::Meta::Comments::CAREFUL
    return answer_set_up(choice) if setup

    refuse!(:receiver_not_ready) unless ::Inclamo::Meta::Comments.receiver_ready?
    refuse_unless_received
    started = ::Inclamo::MetaCommentSource.start(Current.account, source_now, **choice, user: Current.user)
    return answer_set_up(choice) unless started

    bring_subscription_in_order
    render json: { source: present }, status: :created
  end

  # PATCH .../meta/comments { source, no_answer }
  # The one choice that can be changed after the start, at any time: Meta has no
  # part in it. It counts for what the AI decides from now on.
  def update
    no_answer = chosen_no_answer
    refuse!(:ai_not_offered) unless ai?
    row = setup || refuse!(:not_set_up)
    row.update!(no_answer: no_answer)
    render json: { source: present }
  end

  # POST .../meta/comments/access { source, user_token }
  def access
    refuse!(:not_configured) unless ::Inclamo::Meta.app_token
    inbox = chosen_source.inbox
    ::Inclamo::Meta::PageRenewal.new(inbox.channel, @login, deadline: deadline).call { source_now }
    of_inbox = ::Inclamo::Meta::Source.visible_now_to(Current.user).select { |source| source.inbox.id == inbox.id }
    render json: { sources: reading(of_inbox).call }
  rescue ::Inclamo::Meta::PageRenewal::Refused => e
    refuse!(e.code, **{ lost: e.lost }.compact)
  end

  # POST .../meta/comments/subscription { source }
  def subscription
    refuse!(:not_set_up) unless setup
    bring_subscription_in_order
    render json: { source: present }
  end

  private

  # The login opens everything the person has at Facebook. An error tracker
  # reports a request with its body and parameters, unfiltered: from here on
  # neither has it.
  def take_login
    @login = params.delete(:user_token)
    request.parameters.delete('user_token')
    request.request_parameters.delete('user_token')
    request.env['rack.input'] = StringIO.new
    # What Rails keeps of any body, and Rack of a form's.
    %w[RAW_POST_DATA rack.request.form_hash rack.request.form_pairs rack.request.form_vars].each { |name| request.delete_header(name) }
  end

  def refusal_words(code)
    I18n.t("inclamo.meta_comments.errors.#{code}")
  end

  def refuse_unless_offered
    refuse!(:not_offered, :not_found) unless ::Inclamo::Meta::Comments.offered_to?(Current.account.id)
  end

  # Whether the AI may answer comments of the account, connected or not.
  def ai?
    ::Inclamo::Meta::Comments.ai_offered_to?(Current.account.id)
  end

  def answer_silence
    yield
  rescue ::Inclamo::Meta::Error => e
    Rails.logger.warn("Inclamo: the access of #{params[:source]} was not renewed. #{e.message}")
    refuse!(:meta_unavailable, :bad_gateway)
  end

  def chosen_modes
    choice = params[:modes].to_unsafe_h if params[:modes].is_a?(ActionController::Parameters)
    ::Inclamo::Meta::Comments.modes(choice) || refuse!(:invalid_modes)
  end

  def chosen_no_answer(unsaid: nil)
    choice = params.fetch(:no_answer, unsaid)
    ::Inclamo::Meta::Comments::NO_ANSWER.include?(choice) ? choice : refuse!(:invalid_no_answer)
  end

  # As Meta says it at this moment, not a minute ago.
  def refuse_unless_received
    access = reading([chosen_source], fresh: true).access(chosen_source)
    refuse!(:meta_unavailable, :bad_gateway) if access.receive.nil?
    refuse!(:permission_missing, source: present) unless access.receive
  end

  # The chosen source once Meta has answered, which takes a while: whoever
  # lost the role or the inbox meanwhile changes nothing any more.
  def source_now
    administrator = AccountUser.uncached { AccountUser.administrator.exists?(account_id: Current.account.id, user_id: Current.user.id) }
    refuse!(:forbidden, :forbidden) unless administrator

    ::Inclamo::Meta::Source.visible_now_to(Current.user)
                           .find { |source| source.id == chosen_source.id && source.inbox.id == chosen_source.inbox.id } ||
      refuse!(:source_not_found, :not_found)
  end

  # The same choice twice is one person's second click; another one is a second
  # person's, who learns what the first has chosen.
  def answer_set_up(choice)
    row = setup
    known = { modes: row.every_mode, no_answer: row.no_answer }
    refuse!(:already_set_up, :conflict, source: present) unless known == choice

    render json: { source: present }
  end

  def setup
    ::Inclamo::MetaCommentSource.find_by(account_id: Current.account.id, network: chosen_source.network, source_id: chosen_source.external_id)
  end

  def bring_subscription_in_order
    ::Inclamo::Meta::PageSubscription.reconcile(chosen_source.inbox.channel.page_id, deadline: deadline)
  end

  def present
    reading([chosen_source]).call.first
  end

  def reading(sources, **)
    ::Inclamo::Meta::CommentSources.new(Current.account.id, sources, deadline: deadline, **)
  end

  def deadline
    @deadline ||= ::Inclamo::Meta::Deadline.new(TIME_LIMIT)
  end
end
