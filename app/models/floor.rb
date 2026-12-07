class Floor < ApplicationRecord
  include Tenanted
  include Describable

  describable :plan, derived_alt: ->(rec) {
    I18n.t("media.derived_alt.floor_plan", floor: rec.label, building: rec.building.name)
  }

  belongs_to :building
  has_many :rooms, dependent: :nullify
  has_many :floor_plan_hotspots, dependent: :destroy
  # :display backs the floor-plan page's image render. HEIC/HEIF uploads are
  # model-sanctioned and browsers cannot decode them, so the page serves this
  # webp variant, never the original blob. Image renders only — a PDF plan
  # renders as a link to the original (`.variant` on a PDF raises).
  has_one_attached :plan do |attachable|
    attachable.variant :display, resize_to_limit: [ 2048, 2048 ], format: :webp
  end

  validates :label, presence: true, uniqueness: { scope: :building_id }
  validates :plan, content_type: ImageContentTypes::ACCEPTED_WITH_PDF,
                   size: { less_than_or_equal_to: 10.megabytes }

  # Phase 4 Task 9 (Brief §5.3): attribute-shaped remover, same species as
  # Building#remove_photo= (app/models/building.rb) and Room's Task 7
  # remove_* writers — attribute-shaped so it flows through
  # `Building#floors_attributes=` (accepts_nested_attributes_for) +
  # Curation::Apply.call(attributes:) with no separate purge call anywhere.
  def remove_plan=(value)
    plan.purge_later if ActiveModel::Type::Boolean.new.cast(value)
  end
  def remove_plan = false

  def self.with_plans(building)
    building.floors.joins(:plan_attachment).includes(plan_attachment: :blob)
            .sort_by { |floor| floor.label.match?(/\A\d/) ? [ 1, floor.label.to_i, floor.label ] : [ 0, 0, floor.label ] }
  end

  def to_param = label

  def image_plan? = plan.attached? && plan.content_type != "application/pdf"

  def confirm_hotspots!
    pending = floor_plan_hotspots.where(confirmed: false).reject(&:stale?)
    ActiveRecord::Associations::Preloader.new(records: pending, associations: :room).call
    transaction { pending.each { |hotspot| hotspot.update!(confirmed: true) }.size }
  end

  def plan_side_by_side?
    return false unless image_plan?

    width, height = plan.blob.metadata.values_at("width", "height")
    width.present? && height.present? && width.to_f / height <= 1.1
  end
end
