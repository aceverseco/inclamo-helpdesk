# frozen_string_literal: true

# What the chat of a website account says of itself where no site is around it:
# on the page its link opens (capability website-account-agent-connection). On
# its own site the business writes its words beside the chat; on a page of ours
# nobody can, so the page says who answers, who handles the messages and what
# the browser keeps. Here are the facts; the words are the widget's
# (widget/inclamo/LinkNotice.vue), which says nothing in a frame.
module Inclamo::WebsiteWidget::LinkNotice
  module_function

  # Nil for any other account, whose chat is given by no link. `cookie`: whether
  # this page keeps its visitor in a cookie of ours (Custom::WidgetsController).
  def for(inbox, installation_name:, cookie:)
    return unless Inclamo::HelpCenterDoor.of_a_website?(inbox.account)

    {
      # Also while the AI service does not answer for a time: the visitor's
      # messages go on to it, and it answers again by itself.
      ai: Inclamo::WebsiteWidget::Voice.connection_for(inbox).present?,
      # As the page has it, so the same one as under the chat ("Powered by").
      handled_by: installation_name,
      cookie: cookie,
      # By language, since the link may ask for the chat in another than the
      # account's. Empty when the operator named no address.
      privacy_urls: Inclamo::WebsiteSignUp::Language::ALL.index_with { |language| Inclamo::WebsiteSignUp.privacy_url(language) }.compact
    }
  end
end
