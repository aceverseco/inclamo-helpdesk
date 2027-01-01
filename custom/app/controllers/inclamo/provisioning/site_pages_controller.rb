# frozen_string_literal: true

# The store app hands over the pages of the site of a website's account, or says
# why it could not read them (docs/app-website-account.md, part 2). Opened by the
# same signature as the store app's other calls, answered once for a request id
# and recorded as they are, which is what this controller takes from the one it
# extends. No answer, record or log has a word of a page.
class Inclamo::Provisioning::SitePagesController < Inclamo::Provisioning::StoresController
  def update
    payload = Inclamo::Provisioning::SitePagesPayload.new(request.raw_post)
    result = Inclamo::Provisioning::SitePages.new(@verdict.account_id, payload).call
    record("site_pages_#{result}")
    render json: { contract: Inclamo::Provisioning::CONTRACT, account_id: @verdict.account_id, outcome: result == 'existed' ? 'existed' : 'taken' }
  rescue Inclamo::Provisioning::Payload::Invalid => e
    record('site_pages_refused')
    render json: { error: e.code, message: e.message }, status: :unprocessable_entity
  rescue Inclamo::Provisioning::SitePages::Refused => e
    record('site_pages_refused')
    render json: { error: e.code }, status: e.status
  end
end
