class Buildings::Floors::HotspotTracesController < ApplicationController
  include FloorScoped
  include PublicDirectoryChrome
  include FloorPlanEditing

  def create
    authorize @building, :manage_media?
    return redirect_to(building_floor_path(@building, @floor), notice: t("rooms.floor_plan.edit.no_plan")) unless @floor.image_plan?

    created = FloorPlanTrace.propose_for(@floor)
    return nothing_traced if created.empty?

    remaining = Room.for_current_workspace.classroom.where(floor_id: @floor.id).where.not(id: @floor.floor_plan_hotspots.select(:room_id)).count
    remaining.zero? ? traced(created.size) : traced_some(created.size, remaining)
  rescue FloorPlanTrace::Unavailable => error
    Rails.error.report(error, handled: true)
    trace_unavailable
  end

  private

  def traced(count)
    respond_to do |format|
      format.turbo_stream { render turbo_stream: editor_streams(success_toast(t("rooms.floor_plan.hotspots.traced", count: count))) }
      format.html { redirect_to edit_building_floor_path(@building, @floor), notice: t("rooms.floor_plan.hotspots.traced", count: count), status: :see_other }
    end
  end

  def traced_some(count, remaining)
    respond_to do |format|
      format.turbo_stream { render turbo_stream: editor_streams(success_toast(t("rooms.floor_plan.hotspots.traced_some", count: count, remaining: remaining))) }
      format.html { redirect_to edit_building_floor_path(@building, @floor), notice: t("rooms.floor_plan.hotspots.traced_some", count: count, remaining: remaining), status: :see_other }
    end
  end

  def nothing_traced
    respond_to do |format|
      format.turbo_stream { render turbo_stream: warning_toast(t("rooms.floor_plan.hotspots.nothing_traced")) }
      format.html { redirect_to edit_building_floor_path(@building, @floor), alert: t("rooms.floor_plan.hotspots.nothing_traced"), status: :see_other }
    end
  end

  def trace_unavailable
    respond_to do |format|
      format.turbo_stream { render turbo_stream: error_toast(t("rooms.floor_plan.hotspots.trace_unavailable")) }
      format.html { redirect_to edit_building_floor_path(@building, @floor), alert: t("rooms.floor_plan.hotspots.trace_unavailable"), status: :see_other }
    end
  end
end
