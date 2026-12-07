class Rooms::FloorPlans::HotspotsController < ApplicationController
  include RoomScoped
  include PublicDirectoryChrome
  include FloorPlanEditing

  def create
    authorize @room, :manage_media?
    return unless load_floor

    @hotspot = @floor.floor_plan_hotspots.build(workspace: @floor.workspace)
    @hotspot.assign_attributes(hotspot_attributes)
    if @hotspot.save
      redirect_to edit_room_floor_plan_path(@room), notice: t("rooms.floor_plan.hotspots.created"), status: :see_other
    else
      render_editor_failure
    end
  end

  def update
    authorize @room, :manage_media?
    return unless load_floor

    @hotspot = @floor.floor_plan_hotspots.find(params[:id])
    if @hotspot.update(hotspot_attributes)
      redirect_to edit_room_floor_plan_path(@room), notice: t("rooms.floor_plan.hotspots.updated"), status: :see_other
    else
      render_editor_failure
    end
  end

  def destroy
    authorize @room, :manage_media?
    return unless load_floor

    @floor.floor_plan_hotspots.find(params[:id]).destroy!
    redirect_to edit_room_floor_plan_path(@room), notice: t("rooms.floor_plan.hotspots.destroyed"), status: :see_other
  end

  private

  def load_floor
    @floor = @room.floor
    return true if @floor

    redirect_to room_path(@room), notice: t("rooms.floor_plan.no_floor")
    false
  end

  def render_editor_failure
    prepare_floor_plan_editor
    render "rooms/floor_plans/edit", status: :unprocessable_content
  end

  def hotspot_attributes
    attrs = params.expect(floor_plan_hotspot: %i[room_id points confirmed]).to_h.symbolize_keys
    attrs[:room] = Room.for_current_workspace.find_by(id: attrs.delete(:room_id)) if attrs.key?(:room_id)
    attrs[:points] = parse_points(attrs[:points]) if attrs.key?(:points)
    attrs
  end

  def parse_points(raw)
    JSON.parse(raw.to_s)
  rescue JSON::ParserError
    nil
  end
end
