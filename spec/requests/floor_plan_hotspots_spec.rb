require "rails_helper"

RSpec.describe "Floor plan shape editor", type: :request do
  def editor_scene(role: "admin")
    workspace = stub_shared_workspace("rooms-floor-plan-spec-workspace")
    building = create(:building, workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")), filename: "floor-2.png", content_type: "image/png")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MLB1001")
    sign_in(membership_with(role))
    [ floor, room ]
  end

  def corners = [ [ 10, 10 ], [ 40, 10 ], [ 40, 30 ], [ 10, 30 ] ].to_json

  describe "GET edit" do
    it "links to the editor of the building's other image floors" do
      floor, room = editor_scene
      other = create(:floor, building: floor.building, workspace: floor.workspace, label: "3")
      other.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")), filename: "floor-3.png", content_type: "image/png")

      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_link("Floor 3", href: edit_building_floor_path(floor.building, other))
    end

    it "shows an admin the plan, the room picker and the existing shapes" do
      floor, room = editor_scene
      neighbour = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1201", facility_code: "MLB1002")
      create(:floor_plan_hotspot, floor: floor, room: neighbour)

      get edit_building_floor_path(room.building, room.floor)

      expect(response).to have_http_status(:ok)
      expect(page).to have_css("[data-controller~='hotspot-editor'] img")
      expect(page).to have_css("select[name='floor_plan_hotspot[room_id]'] option", text: "1200")
      expect(page).to have_css("li[data-room-id]", count: 2)
      expect(page).to have_css("li[data-room-id='#{neighbour.id}']", text: I18n.t("rooms.floor_plan.edit.confirmed"))
    end

    it "denies a viewer" do
      _floor, room = editor_scene(role: "viewer")

      get edit_building_floor_path(room.building, room.floor)

      expect(response).to have_http_status(:redirect)
      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
    end

    it "sends the admin back to the plan page when the plan is a PDF" do
      floor, room = editor_scene
      floor.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/seating_chart.pdf")), filename: "floor-2.pdf", content_type: "application/pdf")

      get edit_building_floor_path(room.building, room.floor)

      expect(response).to redirect_to(building_floor_path(room.building, room.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.edit.no_plan"))
    end

    it "sends the admin back to the plan page when the floor has no plan" do
      floor, room = editor_scene
      floor.plan.purge

      get edit_building_floor_path(room.building, room.floor)

      expect(response).to redirect_to(building_floor_path(room.building, room.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.edit.no_plan"))
    end
  end

  describe "when the plan image changed" do
    def stale_scene
      floor, room = editor_scene
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room)
      floor.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/room.jpg")), filename: "new.jpg", content_type: "image/jpeg")
      [ floor, room, hotspot ]
    end

    it "warns the admin in the editor and offers to confirm as is" do
      _floor, room, hotspot = stale_scene

      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_text(I18n.t("rooms.floor_plan.edit.stale_warning", count: 1))
      expect(page).to have_css("form[action='#{building_floor_hotspot_path(room.building, room.floor, hotspot)}'] button", text: I18n.t("rooms.floor_plan.edit.confirm_as_is"))
    end

    it "clears the warning once the shape is confirmed as is" do
      _floor, room, hotspot = stale_scene

      patch building_floor_hotspot_path(room.building, room.floor, hotspot), params: { floor_plan_hotspot: { confirmed: "1" } }
      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_no_text(I18n.t("rooms.floor_plan.edit.stale_warning", count: 1))
    end

    it "stops drawing the shape on the public plan page until it is confirmed as is" do
      _floor, room, hotspot = stale_scene

      get building_floor_path(room.building, room.floor)
      expect(page).to have_no_css("svg polygon")

      patch building_floor_hotspot_path(room.building, room.floor, hotspot), params: { floor_plan_hotspot: { confirmed: "1" } }
      get building_floor_path(room.building, room.floor)
      expect(page).to have_css("svg a[href='#{room_path(room)}'] polygon")
    end

    it "lists several stale shapes without extra queries" do
      floor, room, _hotspot = stale_scene
      2.times do |i|
        other = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "13#{i}0", facility_code: "MLB13#{i}0")
        create(:floor_plan_hotspot, floor: floor, room: other)
      end
      floor.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")), filename: "newer.png", content_type: "image/png")

      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_text(I18n.t("rooms.floor_plan.edit.stale_warning", count: 2))
    end
  end

  describe "the plan page" do
    it "offers an admin the editor link" do
      _floor, room = editor_scene

      get building_floor_path(room.building, room.floor)

      expect(page).to have_link(I18n.t("rooms.floor_plan.edit_link"), href: edit_building_floor_path(room.building, room.floor))
    end

    it "does not offer a viewer the editor link" do
      _floor, room = editor_scene(role: "viewer")

      get building_floor_path(room.building, room.floor)

      expect(page).to have_no_link(href: edit_building_floor_path(room.building, room.floor))
    end
  end

  describe "POST create" do
    it "saves a shape on the room's floor and stamps the plan checksum" do
      floor, room = editor_scene

      post building_floor_hotspots_path(room.building, room.floor), params: { floor_plan_hotspot: { room_id: room.id, points: corners } }

      hotspot = floor.floor_plan_hotspots.sole
      expect(hotspot.room).to eq(room)
      expect(hotspot.points).to eq([ [ 10, 10 ], [ 40, 10 ], [ 40, 30 ], [ 10, 30 ] ])
      expect(hotspot.plan_checksum).to eq(floor.plan.blob.checksum)
      expect(response).to redirect_to(edit_building_floor_path(room.building, room.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.hotspots.created"))
    end

    it "re-renders with 422 for a room from another floor" do
      floor, room = editor_scene
      elsewhere = create(:room, building: floor.building, workspace: floor.workspace, floor: create(:floor, building: floor.building, workspace: floor.workspace, label: "3"))

      post building_floor_hotspots_path(room.building, room.floor), params: { floor_plan_hotspot: { room_id: elsewhere.id, points: corners } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(FloorPlanHotspot.count).to eq(0)
    end

    it "re-renders with 422 for a shape that is not valid JSON" do
      _floor, room = editor_scene

      post building_floor_hotspots_path(room.building, room.floor), params: { floor_plan_hotspot: { room_id: room.id, points: "not json" } }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "denies a viewer" do
      _floor, room = editor_scene(role: "viewer")

      post building_floor_hotspots_path(room.building, room.floor), params: { floor_plan_hotspot: { room_id: room.id, points: corners } }

      expect(FloorPlanHotspot.count).to eq(0)
      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
    end
  end

  describe "PATCH update" do
    it "reshapes and confirms a shape" do
      floor, room = editor_scene
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room, confirmed: false)

      patch building_floor_hotspot_path(room.building, room.floor, hotspot), params: { floor_plan_hotspot: { confirmed: "1", points: [ [ 5, 5 ], [ 50, 5 ], [ 50, 50 ] ].to_json } }

      expect(hotspot.reload.confirmed).to be(true)
      expect(hotspot.points).to eq([ [ 5, 5 ], [ 50, 5 ], [ 50, 50 ] ])
      expect(response).to redirect_to(edit_building_floor_path(room.building, room.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.hotspots.updated"))
    end

    it "cannot reach a shape on another floor" do
      _floor, room = editor_scene
      other_floor = create(:floor, building: room.building, workspace: room.workspace, label: "3")
      foreign = create(:floor_plan_hotspot, floor: other_floor)

      patch building_floor_hotspot_path(room.building, room.floor, foreign), params: { floor_plan_hotspot: { confirmed: "0" } }

      expect(response).to have_http_status(:redirect)
      expect(foreign.reload.confirmed).to be(true)
    end

    it "denies a viewer" do
      floor, room = editor_scene(role: "viewer")
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room, confirmed: false)

      patch building_floor_hotspot_path(room.building, room.floor, hotspot), params: { floor_plan_hotspot: { confirmed: "1" } }

      expect(hotspot.reload.confirmed).to be(false)
      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
    end
  end

  describe "DELETE destroy" do
    it "removes a shape" do
      floor, room = editor_scene
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room)

      delete building_floor_hotspot_path(room.building, room.floor, hotspot)

      expect(FloorPlanHotspot.exists?(hotspot.id)).to be(false)
      expect(response).to redirect_to(edit_building_floor_path(room.building, room.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.hotspots.destroyed"))
    end

    it "denies a viewer" do
      floor, room = editor_scene(role: "viewer")
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room)

      delete building_floor_hotspot_path(room.building, room.floor, hotspot)

      expect(FloorPlanHotspot.exists?(hotspot.id)).to be(true)
      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
    end
  end

  describe "Turbo Stream responses" do
    it "answers a confirm with the refreshed shapes, cards and a toast" do
      floor, room = editor_scene
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room, confirmed: false)

      patch building_floor_hotspot_path(room.building, room.floor, hotspot), params: { floor_plan_hotspot: { confirmed: "1" } }, headers: stream_headers

      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(stream_targets).to include("floor_plan_shapes", "floor_plan_rooms", "floor_plan_stale_warning", "toast-pills")
      expect(stream_targets).not_to include("floor_plan_room_picker")
      expect(hotspot.reload.confirmed).to be(true)
    end

    it "answers a delete with the refreshed shapes and cards" do
      floor, room = editor_scene
      hotspot = create(:floor_plan_hotspot, floor: floor, room: room)

      delete building_floor_hotspot_path(room.building, room.floor, hotspot), headers: stream_headers

      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(stream_targets).to include("floor_plan_shapes", "floor_plan_rooms", "floor_plan_room_picker")
      expect(FloorPlanHotspot.exists?(hotspot.id)).to be(false)
    end

    it "answers a create with the refreshed shapes and cards" do
      _floor, room = editor_scene

      post building_floor_hotspots_path(room.building, room.floor), params: { floor_plan_hotspot: { room_id: room.id, points: corners } }, headers: stream_headers

      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(stream_targets).to include("floor_plan_shapes", "floor_plan_rooms", "floor_plan_room_picker")
      expect(room.reload.floor_plan_hotspot).to be_present
    end

    it "answers a failed create with 422 and the errors, leaving the lists alone" do
      _floor, room = editor_scene

      post building_floor_hotspots_path(room.building, room.floor), params: { floor_plan_hotspot: { room_id: "", points: corners } }, headers: stream_headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(stream_targets).to include("floor_plan_errors")
      expect(stream_targets).not_to include("floor_plan_rooms")
    end
  end

  describe "POST confirm all" do
    def three_shapes(floor)
      Array.new(3) do |index|
        other = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "14#{index}0", facility_code: "MLB14#{index}0")
        create(:floor_plan_hotspot, floor: floor, room: other, confirmed: index.zero?)
      end
    end

    it "shows every shape that needs review and redirects with how many" do
      floor, room = editor_scene
      shapes = three_shapes(floor)

      post building_floor_hotspot_confirmation_path(room.building, room.floor)

      expect(response).to redirect_to(edit_building_floor_path(room.building, room.floor))
      expect(flash[:notice]).to eq(I18n.t("rooms.floor_plan.hotspots.confirmed_all", count: 2))
      expect(shapes.map { |shape| shape.reload.confirmed }).to all(be(true))
    end

    it "answers a Turbo request with the refreshed shapes, cards and button" do
      floor, room = editor_scene
      three_shapes(floor)

      post building_floor_hotspot_confirmation_path(room.building, room.floor), headers: stream_headers

      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      targets = response.body.scan(/<turbo-stream action="(?:replace|append)" target="([^"]+)"/).flatten
      expect(targets).to include("floor_plan_shapes", "floor_plan_rooms", "floor_plan_confirm_all", "toast-pills")
    end

    it "denies a viewer" do
      floor, room = editor_scene(role: "viewer")
      shapes = three_shapes(floor)

      post building_floor_hotspot_confirmation_path(room.building, room.floor)

      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
      expect(shapes.map { |shape| shape.reload.confirmed }).to eq([ true, false, false ])
    end
  end

  describe "the confirm all button" do
    it "counts the shapes that need review" do
      floor, room = editor_scene
      2.times do |index|
        other = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "15#{index}0", facility_code: "MLB15#{index}0")
        create(:floor_plan_hotspot, floor: floor, room: other, confirmed: false)
      end

      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_css("#floor_plan_confirm_all button", text: I18n.t("rooms.floor_plan.edit.confirm_all", count: 2))
    end

    it "is not offered when nothing needs review" do
      _floor, room = editor_scene

      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_no_css("#floor_plan_confirm_all button")
    end
  end

  describe "a shape whose room moved to another floor" do
    it "keeps a card with a Delete button so the shape can still be removed" do
      floor, room = editor_scene
      moved = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1300", facility_code: "MLB1300")
      hotspot = create(:floor_plan_hotspot, floor: floor, room: moved)
      moved.update!(floor: create(:floor, building: floor.building, workspace: floor.workspace, label: "3"))

      get edit_building_floor_path(room.building, room.floor)

      expect(page).to have_css("li[data-room-id='#{moved.id}'] form[action='#{building_floor_hotspot_path(room.building, room.floor, hotspot)}'] button", text: I18n.t("rooms.floor_plan.edit.delete"))
      expect(page).to have_no_css("select[name='floor_plan_hotspot[room_id]'] option[value='#{moved.id}']")
    end
  end
end
