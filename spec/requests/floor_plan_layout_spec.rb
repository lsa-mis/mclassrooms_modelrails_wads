require "rails_helper"

RSpec.describe "Floor plan page layout", type: :request do
  def plan_page(width:, height:)
    workspace = stub_shared_workspace("rooms-floor-plan-layout-workspace")
    building = create(:building, workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "floor-2.jpg", content_type: "image/jpeg")
    floor.plan.blob.update!(metadata: floor.plan.blob.metadata.merge("width" => width, "height" => height, "analyzed" => true))
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MLB1001")
    sign_in(membership_with("viewer"))
    get building_floor_path(room.building, room.floor)
  end

  it "puts a portrait plan beside the room cards" do
    plan_page(width: 900, height: 1300)

    expect(page).to have_css("[data-plan-layout='side-by-side']")
  end

  it "stacks a landscape plan above the room cards" do
    plan_page(width: 1600, height: 900)

    expect(page).to have_css("[data-plan-layout='stacked']")
  end

  describe "switching floors" do
    def building_with_two_floors
      workspace = stub_shared_workspace("rooms-floor-plan-nav-workspace")
      building = create(:building, workspace: workspace)
      rooms = %w[1 2].map do |label|
        floor = create(:floor, building: building, workspace: workspace, label: label)
        floor.plan.attach(io: file_fixture("room.jpg").open, filename: "floor-#{label}.jpg", content_type: "image/jpeg")
        create(:room, building: building, workspace: workspace, floor: floor, room_number: "#{label}100", facility_code: "MLB1001")
      end
      sign_in(membership_with("viewer"))
      rooms
    end

    it "links to the other floors' plans and marks the current one" do
      first, second = building_with_two_floors
      get building_floor_path(first.building, first.floor)

      expect(page).to have_link("Floor 2", href: building_floor_path(second.building, second.floor))
      expect(page).to have_css("a[aria-current='page']", text: "Floor 1")
    end

    it "shows no floor links for a building with one plan" do
      first, = building_with_two_floors
      first.building.floors.find_by(label: "2").plan.purge
      get building_floor_path(first.building, first.floor)

      expect(page).to have_no_css("nav[aria-label='Floors of this building']")
    end
  end
end
