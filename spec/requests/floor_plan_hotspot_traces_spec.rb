require "rails_helper"

RSpec.describe "Tracing shapes from the floor plan", type: :request do
  def trace_scene(role: "admin")
    workspace = stub_shared_workspace("rooms-floor-plan-trace-workspace")
    building = create(:building, workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "floor-2.jpg", content_type: "image/jpeg")
    rooms = %w[1200 1201 1202].map do |number|
      create(:room, building: building, workspace: workspace, floor: floor, room_number: number, facility_code: "MLB#{number}")
    end
    sign_in(membership_with(role))
    [ floor, rooms ]
  end

  def traced_shapes_for(floor, *rooms)
    rooms.map { |room| create(:floor_plan_hotspot, floor: floor, room: room, confirmed: false) }
  end

  describe "the button" do
    it "is offered while a classroom has no shape" do
      _floor, rooms = trace_scene

      get edit_building_floor_path(rooms.first.building, rooms.first.floor)

      expect(page).to have_css("#floor_plan_trace button", text: I18n.t("rooms.floor_plan.edit.trace"))
    end

    it "is not offered when every classroom has a shape" do
      floor, rooms = trace_scene
      traced_shapes_for(floor, *rooms)

      get edit_building_floor_path(rooms.first.building, rooms.first.floor)

      expect(page).to have_no_css("#floor_plan_trace button")
    end
  end

  describe "POST create" do
    it "redirects with how many shapes it traced and how many are left" do
      floor, rooms = trace_scene
      allow(FloorPlanTrace).to receive(:propose_for).with(floor) { traced_shapes_for(floor, rooms[0], rooms[1]) }

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor)

      expect(response).to redirect_to(edit_building_floor_path(rooms.first.building, rooms.first.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.hotspots.traced_some", count: 2, remaining: 1))
    end

    it "redirects with a plain message when it traced every classroom" do
      floor, rooms = trace_scene
      allow(FloorPlanTrace).to receive(:propose_for).with(floor) { traced_shapes_for(floor, *rooms) }

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor)

      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.hotspots.traced", count: 3))
    end

    it "answers a Turbo request with the refreshed shapes, cards, buttons and a toast" do
      floor, rooms = trace_scene
      allow(FloorPlanTrace).to receive(:propose_for).with(floor) { traced_shapes_for(floor, rooms[0]) }

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor), headers: stream_headers

      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(stream_targets).to include("floor_plan_shapes", "floor_plan_rooms", "floor_plan_confirm_all", "floor_plan_trace", "floor_plan_room_picker", "toast-pills")
    end

    it "says so when no classroom could be traced on the plan" do
      floor, rooms = trace_scene
      allow(FloorPlanTrace).to receive(:propose_for).with(floor).and_return([])

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor)

      expect(response).to redirect_to(edit_building_floor_path(rooms.first.building, rooms.first.floor))
      expect(flash[:alert]).to eq(I18n.t("rooms.floor_plan.hotspots.nothing_traced"))
      expect(FloorPlanHotspot.count).to eq(0)
    end

    it "says so, and reports the problem, when tracing is not available on the server" do
      floor, rooms = trace_scene
      allow(FloorPlanTrace).to receive(:propose_for).with(floor).and_raise(FloorPlanTrace::Unavailable)
      allow(Rails.error).to receive(:report)

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor)

      expect(flash[:alert]).to eq(I18n.t("rooms.floor_plan.hotspots.trace_unavailable"))
      expect(Rails.error).to have_received(:report).with(instance_of(FloorPlanTrace::Unavailable), handled: true)
    end

    it "denies a viewer" do
      floor, rooms = trace_scene(role: "viewer")
      allow(FloorPlanTrace).to receive(:propose_for)

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor)

      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
      expect(FloorPlanTrace).not_to have_received(:propose_for)
      expect(floor.floor_plan_hotspots).to be_empty
    end

    it "sends the admin back to the plan page when the plan is a PDF" do
      floor, rooms = trace_scene
      floor.plan.attach(io: file_fixture("seating_chart.pdf").open, filename: "floor-2.pdf", content_type: "application/pdf")

      post building_floor_hotspot_trace_path(rooms.first.building, rooms.first.floor)

      expect(response).to redirect_to(building_floor_path(rooms.first.building, rooms.first.floor))
    end
  end
end
