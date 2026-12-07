class Buildings::FloorsController < ApplicationController
  include FloorScoped
  include PublicDirectoryChrome
  include FloorPlanEditing

  def show
    authorize @building, :show?

    @rooms_on_floor = Room.for_current_workspace.classroom.listed
                          .where(floor_id: @floor.id).with_card_data.natural_room_order
    room_ids = @rooms_on_floor.map(&:id)
    @rooms_by_id = @rooms_on_floor.index_by(&:id)
    @hotspots = @floor.floor_plan_hotspots.confirmed.where(room_id: room_ids).reject(&:stale?)
                      .sort_by { |hotspot| room_ids.index(hotspot.room_id) }
    @floors = Floor.with_plans(@building)
    @note_stats = Note.counts_for_rooms(room_ids)
    @saved_room_ids = Current.user.saved_rooms.where(room_id: room_ids).pluck(:room_id, :id).to_h
  end

  def edit
    authorize @building, :manage_media?
    return redirect_to(building_floor_path(@building, @floor), notice: t("rooms.floor_plan.edit.no_plan")) unless @floor.image_plan?

    prepare_floor_plan_editor
  end
end
