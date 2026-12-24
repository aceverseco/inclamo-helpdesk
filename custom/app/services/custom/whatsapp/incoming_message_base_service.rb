# frozen_string_literal: true

# Nothing a customer sends in WhatsApp is lost without a trace, and a failure
# Meta reported stays on the message. Prepended to
# Whatsapp::IncomingMessageBaseService through the extension hook Chatwoot calls
# at the end of the class.
module Custom::Whatsapp::IncomingMessageBaseService
  FILES = Inclamo::WhatsappCloud::UnshownMessage::FILES
  WORDS = %w[text button interactive].freeze

  private

  # Chatwoot keeps the lock of a message for a day, also when the work on it
  # failed, and then the job's next runs take the message for a repeated one.
  def process_messages
    finished = false
    super.tap { finished = true }
  ensure
    inclamo_release_message unless finished
  end

  def lock_message_source_id!
    @inclamo_message_is_ours = super
  end

  # Only the lock this run took: another one may hold it and still be working.
  def inclamo_release_message
    return unless @inclamo_message_is_ours

    ::Redis::Alfred.delete(format(::Whatsapp::MessageDedupLock::KEY_PREFIX, id: messages_data.first[:id]))
  end

  # An event speaks of the messages of the number it is signed for. Chatwoot
  # looks in every inbox of every account.
  def find_message_by_source_id(source_id)
    @message = inbox.messages.find_by(source_id: source_id) if source_id.present?
  end

  # A disappearing message is a message.
  def unprocessable_message_type?(type)
    type != 'ephemeral' && super
  end

  # Chatwoot drops a message that came without the list of contacts, though it
  # says itself who sent it.
  def set_contact_from_message
    if @processed_params[:contacts].blank?
      message = messages_data.first
      sender = { wa_id: message[:from], user_id: message[:from_user_id], parent_user_id: message[:from_parent_user_id] }.compact_blank
      @processed_params = @processed_params.merge(contacts: [sender]) if sender.present?
    end
    super
  end

  def create_messages
    message = messages_data.first
    return super if inclamo_shown?(message)

    log_error(message) if error_webhook_event?(message)
    process_in_reply_to(message)
    # Nothing is read from a message of an unknown shape but its id and its ad.
    create_message(message.slice(:id, :referral), source_id: message[:id])
    @message.update!(content: Inclamo::WhatsappCloud::UnshownMessage.new(message, account).text)
  end

  # Whether Chatwoot saves the message as something staff can see. Its own mark
  # for the rest (`is_unsupported`) sends them to the WhatsApp Business app,
  # which a number of the Cloud API does not have, and hides a caption.
  def inclamo_shown?(message)
    return false if error_webhook_event?(message)

    case message_type
    when *WORDS then message_content(message).present? || referral_attributes(message).present?
    when 'contacts' then Array.wrap(message[:contacts]).any?(Hash)
    when 'location', *FILES then message[message_type].is_a?(Hash)
    else false
    end
  end

  # The message is worth more than its file: whatever went wrong with the file,
  # the message is saved and says so.
  def attach_files
    super
    inclamo_note_lost_file if FILES.include?(message_type) && @message.attachments.empty?
  rescue StandardError => e
    Rails.logger.warn("[WHATSAPP] A file sent to inbox #{inbox.id} was not loaded: " \
                      "#{Inclamo::WhatsappCloud::SafeText.call("#{e.class} #{e.message}", inbox.channel)}")
    inclamo_note_lost_file
  end

  def inclamo_note_lost_file
    @message.content = Inclamo::WhatsappCloud::UnshownMessage.lost_file(@message.content, account)
  end

  def process_statuses
    status = @processed_params[:statuses].first
    if status[:status] == 'failed' && status[:id].present? && !find_message_by_source_id(status[:id])
      raise Inclamo::WhatsappCloud::StatusBeforeMessage, "WhatsApp reports a failure in inbox #{inbox.id}, of a message that is not here"
    end

    super
  end

  # Meta's events come in any order: a late 'sent' is no news about a message
  # that has failed since. Looked at under the lock the change is made under.
  def update_message_with_status(message, status)
    message.with_lock do
      next if status[:status] == 'sent' && message.failed?

      super(message, inclamo_safe_status(status))
    end
  end

  def inclamo_safe_status(status)
    errors = Array.wrap(status[:errors]).grep(Hash)
    return status if errors.empty?

    status.merge(errors: errors.map { |error| error.merge(title: inclamo_safe(error[:title])) })
  end

  def log_error(message)
    errors = Array.wrap(message['errors']).grep(Hash)
    Rails.logger.warn("[WHATSAPP] Meta did not pass on a message to inbox #{inbox.id}: " \
                      "#{inclamo_safe(errors.map { |error| error.values_at('code', 'title').join(' ') }.join(', '))}")
  end

  def inclamo_safe(text)
    Inclamo::WhatsappCloud::SafeText.call(text, inbox.channel)
  end
end
