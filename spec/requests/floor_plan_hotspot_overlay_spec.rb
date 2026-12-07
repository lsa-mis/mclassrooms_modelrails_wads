require "rails_helper"

RSpec.describe "Floor plan clickable shapes", type: :request do
  def plan_scene
    workspace = stub_shared_workspace("rooms-floor-plan-spec-workspace")
    building = create(:building, workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")), filename: "floor-2.png", content_type: "image/png")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MLB1001")
    sign_in(membership_with("viewer"))
    [ floor, room ]
  end

  it "draws a link-wrapped polygon for a confirmed hotspot" do
    floor, room = plan_scene
    neighbour = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1201", facility_code: "MLB1002")
    create(:floor_plan_hotspot, floor: floor, room: neighbour, points: [ [ 10, 10 ], [ 30, 10 ], [ 30, 25.5 ] ])

    get building_floor_path(room.building, room.floor)

    expect(page).to have_css("svg[viewbox='0 0 100 100'] a[href='#{room_path(neighbour)}'][aria-label] polygon[points='10,10 30,10 30,25.5']")
  end

  it "names the shape like the room's card" do
    floor, room = plan_scene
    create(:floor_plan_hotspot, floor: floor, room: room)

    get building_floor_path(room.building, room.floor)

    expect(page).to have_css("svg a[href='#{room_path(room)}'][aria-label='#{ApplicationController.helpers.room_card_title(room)}']")
  end

  it "lists the shapes in the same order as the room cards" do
    floor, room = plan_scene
    neighbour = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1201", facility_code: "MLB1002")
    create(:floor_plan_hotspot, floor: floor, room: neighbour)
    create(:floor_plan_hotspot, floor: floor, room: room)

    get building_floor_path(room.building, room.floor)

    expect(page.all("figure svg a").map { |link| link[:href] }).to eq([ room_path(room), room_path(neighbour) ])
  end

  it "draws the same plan and cards whichever room the page is opened from" do
    floor, room = plan_scene
    neighbour = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1201", facility_code: "MLB1002")
    create(:floor_plan_hotspot, floor: floor, room: room)
    create(:floor_plan_hotspot, floor: floor, room: neighbour)

    get building_floor_path(room.building, room.floor)
    from_room = [ page.find("figure svg").native.to_html, page.find("ul.grid").native.to_html ]
    get building_floor_path(neighbour.building, neighbour.floor)
    from_neighbour = [ page.find("figure svg").native.to_html, page.find("ul.grid").native.to_html ]

    expect(from_room).to eq(from_neighbour)
  end

  it "leaves out unconfirmed shapes" do
    floor, room = plan_scene
    create(:floor_plan_hotspot, floor: floor, room: room, confirmed: false)

    get building_floor_path(room.building, room.floor)

    expect(page).to have_no_css("svg polygon")
  end

  it "leaves out a shape whose room moved to another floor" do
    floor, room = plan_scene
    create(:floor_plan_hotspot, floor: floor, room: room)
    room.update_columns(floor_id: create(:floor, building: floor.building, workspace: floor.workspace, label: "3").id)
    other = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1202", facility_code: "MLB1003")

    get building_floor_path(other.building, other.floor)

    expect(page).to have_no_css("svg polygon")
  end

  it "leaves out a hidden room's shape" do
    floor, room = plan_scene
    hidden = create(:room, :hidden, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1203", facility_code: "MLB1004")
    create(:floor_plan_hotspot, floor: floor, room: hidden)

    get building_floor_path(room.building, room.floor)

    expect(page).to have_no_css("svg polygon")
  end

  it "draws nothing over a PDF plan" do
    floor, room = plan_scene
    floor.plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/seating_chart.pdf")), filename: "floor-2.pdf", content_type: "application/pdf")
    create(:floor_plan_hotspot, floor: floor, room: room)

    get building_floor_path(room.building, room.floor)

    expect(page).to have_no_css("svg polygon")
  end
end
