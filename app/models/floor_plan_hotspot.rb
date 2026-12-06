class FloorPlanHotspot < ApplicationRecord
  MIN_CORNERS = 3
  MAX_CORNERS = 64

  include Tenanted

  belongs_to :floor
  belongs_to :room

  scope :confirmed, -> { where(confirmed: true) }

  validates :room_id, uniqueness: true
  validate :points_form_a_shape
  validate :room_is_on_floor

  before_save :record_plan_checksum

  def stale?
    plan_checksum.present? && plan_checksum != floor.plan.blob&.checksum
  end

  private

  def record_plan_checksum
    self.plan_checksum = floor.plan.attached? ? floor.plan.blob.checksum : nil
  end

  def points_form_a_shape
    corners = points
    return errors.add(:points, :invalid) unless corners.is_a?(Array) && corners.size.between?(MIN_CORNERS, MAX_CORNERS)
    return errors.add(:points, :invalid) unless corners.all? { |c| c.is_a?(Array) && c.size == 2 && c.all? { |n| n.is_a?(Numeric) && n.between?(0, 100) } }

    errors.add(:points, :invalid) if area.zero?
  end

  def area
    corners = points + [ points.first ]
    corners.each_cons(2).sum { |(x1, y1), (x2, y2)| (x1 * y2) - (x2 * y1) }.abs / 2.0
  end

  def room_is_on_floor
    errors.add(:room, :invalid) if room && room.floor_id != floor_id
  end
end
