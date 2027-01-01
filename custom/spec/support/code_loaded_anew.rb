# frozen_string_literal: true

# Runs what Rails runs once it has loaded the code (`to_prepare`), as a process
# that starts does; the overlay registers its schedule and its hooks there.
#
# Chatwoot subscribes its listeners there too, and would subscribe each of them
# once more: every later example of the same run would then handle an event as
# many times over. They stay as they are.
module CodeLoadedAnew
  def load_code_anew
    allow(Dispatcher.instance).to receive(:load_listeners)
    Rails.application.reloader.prepare!
  end
end
