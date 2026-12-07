class Rooms::FloorPlansController < ApplicationController
  include RoomScoped
  include PublicDirectoryChrome
  include FloorPlanEditing

  before_action :redirect_hidden_room_for_non_admins

  def show
    authorize @room, :show?
    @floor = @room.floor
    return redirect_to(room_path(@room), notice: t("rooms.floor_plan.no_floor")) if @floor.nil?

    @rooms_on_floor = Room.for_current_workspace.classroom.listed
                          .where(floor_id: @floor.id).with_card_data.natural_room_order
    room_ids = @rooms_on_floor.map(&:id)
    @rooms_by_id = @rooms_on_floor.index_by(&:id)
    @hotspots = @floor.floor_plan_hotspots.confirmed.where(room_id: room_ids).reject(&:stale?)
                      .sort_by { |hotspot| room_ids.index(hotspot.room_id) }
    @note_stats = Note.counts_for_rooms(room_ids)
    @saved_room_ids = Current.user.saved_rooms.where(room_id: room_ids).pluck(:room_id, :id).to_h
  end

  def edit
    authorize @room, :manage_media?
    @floor = @room.floor
    return redirect_to(room_path(@room), notice: t("rooms.floor_plan.no_floor")) if @floor.nil?
    return redirect_to(room_floor_plan_path(@room), notice: t("rooms.floor_plan.edit.no_plan")) unless @floor.image_plan?

    prepare_floor_plan_editor
  end

  private

  def redirect_hidden_room_for_non_admins
    return unless @room.hidden?
    return if current_grant.admin?

    redirect_to find_a_room_path, notice: t("rooms.inactive_notice")
  end
end
