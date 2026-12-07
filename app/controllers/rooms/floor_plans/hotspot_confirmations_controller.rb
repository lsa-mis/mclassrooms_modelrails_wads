class Rooms::FloorPlans::HotspotConfirmationsController < ApplicationController
  include RoomScoped
  include PublicDirectoryChrome
  include FloorPlanEditing

  def create
    authorize @room, :manage_media?
    return unless load_floor

    count = @floor.confirm_hotspots!
    respond_to do |format|
      format.turbo_stream { render turbo_stream: editor_streams(success_toast(t("rooms.floor_plan.hotspots.confirmed_all", count: count)), picker: false) }
      format.html { redirect_to edit_room_floor_plan_path(@room), notice: t("rooms.floor_plan.hotspots.confirmed_all", count: count), status: :see_other }
    end
  end
end
