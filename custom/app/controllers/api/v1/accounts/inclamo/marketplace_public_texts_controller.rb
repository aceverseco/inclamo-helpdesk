# frozen_string_literal: true

# Public questions and reviews of the account's shops on marketplaces, and the
# shop's answers to them (capability rozetka-questions-and-reviews), for the
# members of the shops' inboxes. A text of a shop that is someone else's, a lost
# and a made-up one get one and the same answer, and so does everybody where the
# operator has not switched public texts on.
class Api::V1::Accounts::Inclamo::MarketplacePublicTextsController < Api::V1::Accounts::BaseController
  # What a person writes is hidden from the request log there.
  include Api::V1::Accounts::Inclamo::MetaPublicReplies

  Refused = ::Inclamo::Marketplaces::PublicAnswers::Refused
  # Of an entry that is another than the page shows: it comes along as it is now.
  CONFLICTS = %i[changed unconfirmed unpublished no_text answered cabinet not_connected gone].freeze

  # Not rescue_from: by then Chatwoot has reset the locale and the account.
  around_action :answer_refusals
  before_action :refuse_unless_switched_on

  # GET .../marketplaces/public-texts?shop=&kind=&waiting=&cursor=
  def index
    page = entries.page(shop: chosen_shop, kind: chosen_kind, waiting: ActiveModel::Type::Boolean.new.cast(params[:waiting]) == true,
                        cursor: params[:cursor])
    render json: { entries: presenter.list(page.rows), waiting: page.waiting, next: page.next, shops: presenter.shops(entries.shops.to_a) }
  rescue ::Inclamo::Marketplaces::PublicEntries::InvalidCursor
    refuse!(:invalid_cursor)
  end

  # GET .../marketplaces/public-texts/:id
  def show
    render json: detail(entry.id)
  end

  # POST .../marketplaces/public-texts/:id/answers { text, operation_id, seen }
  def answer
    ::Inclamo::Marketplaces::PublicAnswers.new(entry, user: Current.user).give(text, operation_id: operation_id, seen: params[:seen])
    render json: { entry: detail(entry.id) }, status: :created
  end

  private

  def answer_refusals
    yield
  rescue Refused => e
    conflict = CONFLICTS.include?(e.code)
    now = entries.find(@entry.id) if conflict
    words = I18n.t("inclamo.marketplaces.public_texts.errors.#{e.code}", platform: platform_title, **e.facts)
    render json: { error: e.code, message: words, entry: now && presenter.detail(now) }.compact, status: conflict ? :conflict : status_of(e.code)
  end

  def refuse!(code)
    raise Refused, code
  end

  def status_of(code)
    { not_found: :not_found, over_budget: :bad_gateway, slow_down: :bad_gateway, no_answer: :bad_gateway }.fetch(code, :unprocessable_entity)
  end

  def platform_title
    ::Inclamo::Marketplaces.adapter_class(@entry.connection.platform).title if @entry
  end

  def refuse_unless_switched_on
    refuse!(:not_found) if ::Inclamo::Marketplaces.public_platforms.empty?
  end

  def entries
    @entries ||= ::Inclamo::Marketplaces::PublicEntries.new(Current.account.id, Current.user.assigned_inboxes)
  end

  def entry
    @entry ||= entries.find(params[:id]) || refuse!(:not_found)
  end

  # As it is now: an answer changes it.
  def detail(id)
    presenter.detail(entries.find(id) || refuse!(:not_found))
  end

  def presenter
    @presenter ||= ::Inclamo::Marketplaces::PublicPresenter.new
  end

  def chosen_shop
    return if params[:shop].blank?

    entries.shops.find_by(id: params[:shop])&.id || refuse!(:not_found)
  end

  def chosen_kind
    return if params[:kind].blank?

    ::Inclamo::Marketplaces::PublicEntries::KINDS.key?(params[:kind]) ? params[:kind] : refuse!(:invalid_kind)
  end
end
