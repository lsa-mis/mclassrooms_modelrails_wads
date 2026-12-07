class Buildings::Floors::HotspotConfirmationsController < ApplicationController
  include FloorScoped
  include PublicDirectoryChrome
  include FloorPlanEditing

  def create
    authorize @building, :manage_media?

    count = @floor.confirm_hotspots!
    respond_to do |format|
      format.turbo_stream { render turbo_stream: editor_streams(success_toast(t("rooms.floor_plan.hotspots.confirmed_all", count: count)), picker: false) }
      format.html { redirect_to edit_building_floor_path(@building, @floor), notice: t("rooms.floor_plan.hotspots.confirmed_all", count: count), status: :see_other }
    end
  end
end
