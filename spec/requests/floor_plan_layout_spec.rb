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
    get room_floor_plan_path(room)
  end

  it "puts a portrait plan beside the room cards" do
    plan_page(width: 900, height: 1300)

    expect(page).to have_css("[data-plan-layout='side-by-side']")
  end

  it "stacks a landscape plan above the room cards" do
    plan_page(width: 1600, height: 900)

    expect(page).to have_css("[data-plan-layout='stacked']")
  end
end
