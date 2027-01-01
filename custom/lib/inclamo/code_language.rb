# frozen_string_literal: true

module Inclamo
  # The language named at the start of a code block is text, as all the rest of an
  # article or a message is. Prepended to Chatwoot's renderers of both
  # (custom/config/overlay.rb).
  module CodeLanguage
    def code_block(node)
      node.fence_info = escape_html(node.fence_info)
      super
    end
  end
end
