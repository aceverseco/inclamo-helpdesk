# frozen_string_literal: true

# What the calls that choose a product or a link for a publication have in
# common, on the page of published posts (capability meta-post-bindings) and
# beside its comments (capability social-comments): the choice is written over
# the revision the person saw, and a product must be one the store can offer
# now. Goes with MetaAnswers and StoreAnswers.
module Api::V1::Accounts::Inclamo::BindingAnswers
  private

  def answer_conflict
    yield
  rescue ::Inclamo::Meta::BindingEditor::Conflict => e
    render json: { error: 'binding_conflict', message: refusal_words(:binding_conflict), binding: present(e.current) }, status: :conflict
  end

  def revision
    params[:revision].to_s.match?(/\A\d{1,9}\z/) ? params[:revision].to_i : refuse!(:invalid_revision)
  end

  def product_gid(id)
    id.is_a?(String) && id.match?(::Inclamo::MetaPostBinding::PRODUCT_GID) ? id : refuse!(:invalid_product)
  end

  # Asks the store itself, so its errors are answer_from_catalogue's.
  def refuse_unless_offered(gid, catalogue)
    @products = ::Inclamo::Shopify::ProductFacts.new(catalogue)
    state = @products.ask(gid)[:state]
    refuse!(:product_not_found) if state == 'missing'
    refuse!(:product_unavailable) unless state == 'active'
  end

  def products
    @products ||= ::Inclamo::Shopify::ProductFacts.new(::Inclamo::Shopify::Catalogue.new(Current.account.id))
  end

  def present(binding)
    ::Inclamo::Meta::BindingPresenter.new(products, [binding].compact).call(binding)
  end
end
