# frozen_string_literal: true

# Whether the shopper of a conversation may be answered now, for the notice
# over the composer. Open to every member who may see the conversation. All
# null in a channel this is not decided for.
class Api::V1::Accounts::Inclamo::ReplyWindowsController < Api::V1::Accounts::Conversations::BaseController
  def show
    window = ::Inclamo::Meta::ReplyWindow.for(@conversation)
    render json: window || { state: nil, reason: nil, until: nil, seconds_left: nil }
  end
end
