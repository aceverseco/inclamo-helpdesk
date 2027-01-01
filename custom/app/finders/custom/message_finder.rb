# frozen_string_literal: true

# A page of a conversation's messages goes on where the one before it ended.
# Chatwoot finds that place by the message's number: the higher it is, the later
# the message. In the inbox of an external channel that does not hold. What a
# buyer wrote on the platform may be read only after a teammate or the AI agent
# has written something later, and then it would be on no page at all. There the
# place goes by the time, and within one moment by the number, as the dashboard
# picks the message it begins with. Prepended through the extension hook at the
# end of Chatwoot's finder.
module Custom::MessageFinder
  private

  def messages_before(before_id)
    before = by_time(before_id)
    return super unless before

    messages.reorder(created_at: :desc, id: :desc).where("#{PLACE} < (?, ?)", *before).limit(20).reverse
  end

  def messages_between(after_id, before_id)
    after = by_time(after_id)
    before = by_time(before_id) if after
    return super unless before

    messages.reorder(created_at: :asc, id: :asc).where("#{PLACE} >= (?, ?) AND #{PLACE} < (?, ?)", *after, *before).limit(1000)
  end

  PLACE = '(messages.created_at, messages.id)'
  private_constant :PLACE

  # The place of a message as [time, number], or nil where Chatwoot's own way
  # will do.
  def by_time(id)
    return if oversized_message_id?(id) || Inclamo::ExternalChannels.of_conversation(@conversation).nil?

    @conversation.messages.unscope(:order).where(id: id).pick(:created_at, :id)
  end
end
