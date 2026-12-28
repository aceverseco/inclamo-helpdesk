# frozen_string_literal: true

# A voice session for a visitor of the website widget (capability
# website-widget-experience; docs/ai-connector.md §1.5). The widget asks with
# its website token and its visitor's token, as each of its calls does. In
# this order, each refusal before the AI service is asked:
#   1. the inbox's voice setting, the account in the rollout, the AI agent
#      answering in the inbox and voice not off by the AI service's own word
#      (Inclamo::WebsiteWidget::Voice), else voice_off;
#   2. the page the widget is framed in is the inbox's site, else foreign_site;
#   3. the AI service is asked with the connection's bot token, at most
#      TIME_LIMIT seconds, and its answer is passed on as the session, as a
#      cap with the seconds to wait, or as voice_unavailable. When it says that
#      no call can be taken now, the button is hidden for the next visitors
#      too, for an hour at most (Inclamo::Ai::VoiceState).
# Before all of them, Inclamo::WebsiteWidget::VoiceLimit counts the requests
# per address and website. The page is what the widget reports, so check 2
# keeps the widget off other sites' pages and does not stop a direct request.
# The visitor's address and time zone go to the AI service and to no line
# this controller logs: the page and the time zone are filtered out of the
# request's parameters (custom/config/overlay.rb).
class Api::V1::Widget::Inclamo::VoiceSessionsController < Api::V1::Widget::BaseController
  # The AI service waits 12 s for its voice gateway. A second more lets
  # its own answer about a slow gateway arrive, and holds a Puma thread no longer.
  TIME_LIMIT = 13
  MESSAGES = {
    'voice_off' => 'Voice is not offered in this chat.',
    'foreign_site' => 'Voice is offered only on the website of this chat.',
    'rate_limited' => 'Too many voice calls right now. Try again later.',
    'voice_unavailable' => 'Voice is not available now. The chat still works.'
  }.freeze

  def create
    response.headers['Cache-Control'] = 'no-store'
    connection = ::Inclamo::WebsiteWidget::Voice.connection_offering(inbox_of_widget)
    return refuse(:forbidden, 'voice_off', 'voice_off') unless connection
    return refuse(:forbidden, 'foreign_site', 'foreign_site') unless ::Inclamo::WebsiteWidget::Voice.site_page?(@web_widget, params[:page_origin])

    session = ask(connection)
    Rails.logger.info("[inclamo] voice session for inbox #{inbox_of_widget.id} of account #{inbox_of_widget.account_id}")
    render json: session.to_h, status: :created
  rescue ::Inclamo::Ai::Error::VoiceCapped => e
    refuse(:too_many_requests, 'rate_limited', 'capped', retry_after: e.retry_after)
  rescue ::Inclamo::Ai::Error::VoiceNotNow => e
    ::Inclamo::Ai::VoiceState.refused_press(connection, e)
    refuse(:service_unavailable, 'voice_unavailable', e.reason)
  rescue ::Inclamo::Ai::Error::VoiceUnavailable => e
    refuse(:service_unavailable, 'voice_unavailable', e.reason)
  rescue ::Inclamo::Ai::Error::NotAnswered
    refuse(:service_unavailable, 'voice_unavailable', 'not_answered')
  end

  private

  def inbox_of_widget
    @web_widget.inbox
  end

  def ask(connection)
    visitor = { ip: request.remote_ip }
    zone = ::Inclamo::WebsiteWidget::Voice.time_zone(params[:time_zone])
    visitor[:time_zone] = zone if zone
    ::Inclamo::Ai::ServiceClient.new.voice_session(
      service_url: connection.service_url, connection_id: connection.connection_id, token: connection.agent_bot.access_token.token,
      inbox_id: inbox_of_widget.id, visitor: visitor, time_limit: TIME_LIMIT
    )
  end

  # The refusal for the widget, and its reason for the log, without the visitor.
  def refuse(status, error, reason, retry_after: nil)
    Rails.logger.info("[inclamo] voice session refused for inbox #{inbox_of_widget.id} of account #{inbox_of_widget.account_id}: #{reason}")
    body = { error: error, message: MESSAGES.fetch(error) }
    body[:retry_after] = retry_after if retry_after
    response.headers['Retry-After'] = retry_after.to_s if retry_after
    render json: body, status: status
  end
end
