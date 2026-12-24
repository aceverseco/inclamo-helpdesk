# frozen_string_literal: true

# The product or link bound to one published post or Reel, and what changed
# of late (capability meta-post-bindings). A publication is named by the ref
# the gallery gave for it. A choice is only recorded: nothing is sent.
class Api::V1::Accounts::Inclamo::MetaBindingsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaAnswers
  include Api::V1::Accounts::Inclamo::StoreAnswers

  CHANGES = 200

  before_action :find_place, except: [:index]
  around_action :answer_conflict, only: [:update, :destroy]

  # GET .../meta/bindings?since=: the bindings of the member's sources written
  # since, cleared ones too, the oldest first. `checked_at` is the next `since`.
  def index
    checked_at = ::Inclamo::MetaPostBinding.checked_at
    changed = ::Inclamo::MetaPostBinding.of_sources(Current.account.id, sources).where(updated_at: since..)
                                        .includes(:updated_by).order(:updated_at, :id).limit(CHANGES + 1).to_a
    shown = changed.first(CHANGES)
    more = changed.size > shown.size
    checked_at = [checked_at, shown.last.updated_at].min if more
    presenter = ::Inclamo::Meta::BindingPresenter.new(products, shown)
    render json: {
      bindings: shown.map { |one| { source: "#{one.network}:#{one.source_id}", publication_id: one.publication_id, binding: presenter.call(one) } },
      has_more: more, checked_at: checked_at.utc.iso8601(6)
    }
  end

  # GET .../meta/binding?publication=
  def show
    render json: { binding: present(editor.current) }
  end

  # PUT .../meta/binding { publication, revision, product_id | url }
  def update
    chosen = choice
    current = editor.seen!(revision)
    # Already so: the store is not asked about a product nobody changes.
    return render json: { binding: present(current) } if current&.choice == { product_gid: nil, url: nil, **chosen }
    return render json: { binding: write(chosen) } if chosen.key?(:url)

    answer_from_catalogue do |catalogue|
      @products = ::Inclamo::Shopify::ProductFacts.new(catalogue)
      refuse_unless_offered(@products.ask(chosen[:product_gid]))
      { binding: write(chosen) }
    end
  end

  # DELETE .../meta/binding?publication=&revision=
  def destroy
    render json: { binding: write({}) }
  end

  private

  def answer_conflict
    yield
  rescue ::Inclamo::Meta::BindingEditor::Conflict => e
    render json: { error: 'binding_conflict', message: refusal_words(:binding_conflict), binding: present(e.current) }, status: :conflict
  end

  def find_place
    @place = ::Inclamo::Meta::PublicationRef.read(Current.account.id, params[:publication])
    refuse_unless_within(sources)
  end

  def refuse_unless_within(visible)
    source = visible.find { |one| one.network == @place.network && one.external_id == @place.source_id } if @place
    refuse!(:publication_not_found, :not_found) unless source
  end

  # The member may have lost the inbox while the store was asked.
  def write(chosen)
    refuse_unless_within(::Inclamo::Meta::Source.visible_now_to(Current.user))
    present(editor.write!(revision: revision, choice: chosen))
  end

  def editor
    @editor ||= ::Inclamo::Meta::BindingEditor.new(account_id: Current.account.id, place: @place, user: Current.user)
  end

  def choice
    product_id, url = params.values_at(:product_id, :url).map(&:presence)
    refuse!(:one_choice_required) unless [product_id, url].one?
    return { url: ::Inclamo::Meta::WebLink.normalize(url) || refuse!(:invalid_url) } if url

    refuse!(:invalid_product) unless product_id.is_a?(String) && product_id.match?(::Inclamo::MetaPostBinding::PRODUCT_GID)
    { product_gid: product_id }
  end

  def revision
    params[:revision].to_s.match?(/\A\d{1,9}\z/) ? params[:revision].to_i : refuse!(:invalid_revision)
  end

  # A year of more digits reads as a time that the database cannot hold.
  def since
    time = Time.iso8601(params[:since].to_s)
    time.year.between?(0, 9999) ? time : refuse!(:invalid_since)
  rescue ArgumentError
    refuse!(:invalid_since)
  end

  def refuse_unless_offered(product)
    refuse!(:product_not_found) if product[:state] == 'missing'
    refuse!(:product_unavailable) unless product[:state] == 'active'
  end

  def products
    @products ||= ::Inclamo::Shopify::ProductFacts.new(::Inclamo::Shopify::Catalogue.new(Current.account.id))
  end

  def present(binding)
    ::Inclamo::Meta::BindingPresenter.new(products, [binding].compact).call(binding)
  end
end
