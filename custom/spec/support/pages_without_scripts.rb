# frozen_string_literal: true

# Pages are drawn from built scripts and styles, which the backend's tests do not
# have: their tags are left out, and a browser's tests load the real ones.
RSpec.shared_context 'with pages without scripts' do
  before do
    %i[vite_client_tag vite_javascript_tag vite_stylesheet_tag].each do |tag|
      allow_any_instance_of(ActionView::Base).to receive(tag).and_return(''.html_safe) # rubocop:disable RSpec/AnyInstance
    end
  end
end
