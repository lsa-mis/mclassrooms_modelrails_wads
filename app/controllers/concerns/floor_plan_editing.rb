module FloorPlanEditing
  extend ActiveSupport::Concern

  private

  def prepare_floor_plan_editor
    @hotspots = @floor.floor_plan_hotspots.includes(room: :building).order(:id)
    taken = @hotspots.map(&:room_id)
    @free_rooms = Room.for_current_workspace.classroom.where(floor_id: @floor.id).where.not(id: taken)
                      .includes(:building).natural_room_order
    @hotspot ||= FloorPlanHotspot.new
  end
end
