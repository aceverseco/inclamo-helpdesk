# frozen_string_literal: true

# The AI agent of an account of a website, for administrators only (capability
# website-account-agent-connection): what it answers from and why it is silent
# (Inclamo::WebsiteAgentPage), the move of the site into articles, whether the help
# center they are in is open to everybody, and connecting the agent again that a
# person disconnected.
#
# Every answer holds all the facts, so the store app is asked for its side when it
# was not within the last minute.
class Api::V1::Accounts::Inclamo::WebsiteAgentsController < Api::V1::Accounts::BaseController
  before_action :require_administrator, :require_website_account

  ERROR_STATUS = { forbidden: :forbidden, no_website_account: :not_found, move_not_now: :conflict, already_connected: :conflict,
                   busy: :conflict, not_answered: :bad_gateway }.freeze

  def show
    render json: facts
  end

  # POST: the site is to be moved into articles again. The app is told with the
  # notices' next run.
  def move
    return refuse(:no_site) unless page.site
    return refuse(:move_not_now) unless ::Inclamo::SiteMove.of(Current.account).ask(Current.user)

    render json: facts
  end

  # PUT { open: true | false }
  def help_center
    open = params[:open]
    return refuse(:invalid_help_center) unless [true, false].include?(open)

    ::Inclamo::SiteMove.of(Current.account).help_center.update!(archived: !open)
    Rails.logger.info("[inclamo] the help center of account #{Current.account.id} was #{open ? 'opened' : 'closed'} by user #{Current.user.id}")
    render json: facts
  end

  # POST: the app is to connect the agent again, within ten minutes.
  def connect
    raise ::Inclamo::Ai::Error::AlreadyConnected unless ::Inclamo::AiConnection.find_by(account_id: Current.account.id)&.disconnected?

    question.connect_again
    render json: facts
  rescue ::Inclamo::Ai::Error => e
    refuse(e.code)
  end

  private

  def question
    @question ||= ::Inclamo::WebsiteAccountNotices::Question.new(Current.account)
  end

  def page(**app)
    ::Inclamo::WebsiteAgentPage.new(Current.account, **app)
  end

  def facts
    page(app: question.answer, connect_asked_at: question.connect_asked_at).facts
  end

  def require_administrator
    refuse(:forbidden) unless Current.account_user&.administrator?
  end

  def require_website_account
    refuse(:no_website_account) unless ::Inclamo::HelpCenterDoor.of_a_website?(Current.account)
  end

  def refuse(code)
    code = code.to_sym
    render json: { error: code, message: I18n.t("inclamo.ai_connection.errors.#{code}") }, status: ERROR_STATUS.fetch(code, :unprocessable_entity)
  end
end
