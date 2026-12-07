module FloorPlanEditing
  extend ActiveSupport::Concern

  private

  def prepare_floor_plan_editor
    @hotspots = @floor.floor_plan_hotspots.order(:id)
    @hotspot_by_room = @hotspots.index_by(&:room_id)
    rooms = Room.for_current_workspace
    @rooms_on_floor = rooms.where(floor_id: @floor.id).merge(Room.classroom)
                           .or(rooms.where(id: @hotspot_by_room.keys))
                           .includes(:building).natural_room_order
    @free_rooms = @rooms_on_floor.reject { |room| @hotspot_by_room.key?(room.id) }
    @hotspot ||= FloorPlanHotspot.new
    @floors = Floor.with_plans(@building).select(&:image_plan?)
  end

  def editor_streams(*extra, picker: true)
    @hotspot = nil
    prepare_floor_plan_editor
    parts = %w[shapes rooms confirm_all trace stale_warning errors]
    parts.insert(2, "room_picker") if picker
    parts.map do |part|
      turbo_stream.replace("floor_plan_#{part}", partial: "buildings/floors/editor_#{part}")
    end + extra
  end
end
