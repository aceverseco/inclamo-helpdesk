# frozen_string_literal: true

# The chat of a website account opened by its own link, with no site around it
# (capability website-account-agent-connection). On a site the widget's script
# keeps the visitor's token in the site's cookie; here nothing does, and each
# opening would be another visitor, who never sees the team's answer. So the
# helpdesk keeps it in a cookie of its own, one for each chat, for as long as the
# token lives.
#
# The browser itself says that it opens a page of its own (`Sec-Fetch-Dest`). In a
# site's frame, and for a browser that does not say, the chat is as Chatwoot has
# it and the cookie is neither set nor read. So it is for an address that names
# its visitor.
module Custom::WidgetsController
  private

  def set_token
    @by_link = opened_by_link?
    params[:cw_conversation] = cookies[visitor_cookie] if @by_link
    super
  end

  # Chatwoot has a visitor by now: the one of the cookie, or a new one.
  def build_contact
    super
    return if !@by_link || @token == cookies[visitor_cookie]

    expires = Time.zone.at(::Widget::TokenService.new(token: @token).decode_token.fetch(:exp))
    cookies[visitor_cookie] = { value: @token, path: '/widget', httponly: true, same_site: :lax, secure: request.ssl?, expires: expires }
  end

  def opened_by_link?
    request.headers['Sec-Fetch-Dest'] == 'document' && params[:cw_conversation].blank? &&
      Inclamo::HelpCenterDoor.of_a_website?(@web_widget.inbox.account)
  end

  def visitor_cookie
    "inclamo_chat_#{@web_widget.website_token}"
  end
end
