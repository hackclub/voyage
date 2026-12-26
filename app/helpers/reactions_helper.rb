# frozen_string_literal: true

module ReactionsHelper
  def reaction_icon(kind)
    return render(Ui::IconComponent.new(:heart, class: "reactions__icon reactions__icon--like")) if kind.url.nil?

    image_tag kind.url, alt: "", class: "reactions__icon", loading: "lazy", skip_pipeline: true
  end
end
