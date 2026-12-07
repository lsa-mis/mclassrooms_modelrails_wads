require "rails_helper"

RSpec.describe "Floor plan page layout", type: :system do
  def portrait_plan_room
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "mason-2.jpg", content_type: "image/jpeg")
    floor.plan.blob.update!(metadata: floor.plan.blob.metadata.merge("width" => 900, "height" => 1300, "analyzed" => true))
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MAS1200")
    create(:room, building: building, workspace: workspace, floor: floor, room_number: "1201", facility_code: "MAS1201")
    sign_in_via_form(create(:user))
    room
  end

  def rect_of(selector)
    page.evaluate_script("(function(r){ return {left: r.left, right: r.right, top: r.top, bottom: r.bottom} })(document.querySelector(\"#{selector}\").getBoundingClientRect())")
  end

  it "puts the room cards beside a portrait plan on a wide screen" do
    room = portrait_plan_room
    page.driver.browser.resize(width: 1440, height: 900)

    visit building_floor_path(room.building, room.floor)

    plan = rect_of("figure img")
    cards = rect_of("ul li")
    expect(cards["left"]).to be >= plan["right"]
    expect(plan["bottom"]).to be <= 900
  end

  it "stacks the room cards under the plan on a narrow screen" do
    room = portrait_plan_room
    page.driver.browser.resize(width: 390, height: 900)

    visit building_floor_path(room.building, room.floor)

    expect(rect_of("ul li")["top"]).to be >= rect_of("figure img")["bottom"]
  end
end
