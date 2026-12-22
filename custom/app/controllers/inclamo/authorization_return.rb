# frozen_string_literal: true

# What the addresses share where another service sends an administrator's
# browser back after its own authorization page: the state is used up before
# anything else is looked at (Inclamo::ConnectState), the answer is not kept by
# the browser or passed on as a referrer, and somebody whose state names no
# account of this installation gets a short page instead of a redirect.
module Inclamo::AuthorizationReturn
  extend ActiveSupport::Concern

  included do
    before_action :only_the_browser
  end

  private

  # Only the person's browser comes back here: a HEAD (a link checker, a
  # preview) uses nothing up.
  def only_the_browser
    return head(:no_content) if request.head?

    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
  end

  # state: an Inclamo::ConnectState.
  def take_state(state)
    state.take(params[:state], cookies[state.cookie]).tap { cookies.delete(state.cookie, path: state.cookie_path) }
  end

  # The user who pressed Connect, while still an administrator of the
  # account and the account still active.
  def administrator(account, user_id)
    return if account.suspended?

    AccountUser.find_by(account_id: account.id, user_id: user_id)&.then { |member| member.user if member.administrator? }
  end

  # texts: the key of `title`, `open_helpdesk` and the reasons.
  def plain_page(texts, reason, status)
    title, text, link = [:title, reason, :open_helpdesk].map { |key| ERB::Util.html_escape(I18n.t("#{texts}.#{key}")) }
    render status: status, html: <<~HTML.html_safe # rubocop:disable Rails/OutputSafety
      <!DOCTYPE html>
      <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>#{title}</title></head>
      <body style="font-family: sans-serif; max-width: 32rem; margin: 4rem auto; padding: 0 1rem; line-height: 1.5">
      <h1 style="font-size: 1.25rem">#{title}</h1><p>#{text}</p><p><a href="/app">#{link}</a></p>
      </body></html>
    HTML
  end
end
