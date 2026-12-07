require "rails_helper"

RSpec.describe "Floor plan shape highlights its room card", type: :system do
  def plan_with_two_shapes
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "mason-2.jpg", content_type: "image/jpeg")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MAS1200")
    neighbour = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1201", facility_code: "MAS1201")
    create(:floor_plan_hotspot, floor: floor, room: room, points: [ [ 5, 5 ], [ 45, 5 ], [ 45, 40 ], [ 5, 40 ] ])
    create(:floor_plan_hotspot, floor: floor, room: neighbour, points: [ [ 55, 5 ], [ 95, 5 ], [ 95, 40 ], [ 55, 40 ] ])
    sign_in_via_form(create(:user))
    [ room, neighbour ]
  end

  def card_for(room) = find("li[data-room-id='#{room.id}']")

  it "highlights the card while the pointer is over its shape" do
    room, neighbour = plan_with_two_shapes
    visit room_floor_plan_path(room)

    find("figure svg a[href='#{room_path(neighbour)}']").hover

    expect(card_for(neighbour)).to match_css("[data-highlighted]")
    expect(card_for(room)).to have_no_css("[data-highlighted]", wait: 0)
  end

  it "stops highlighting the card when the pointer leaves the shape" do
    room, neighbour = plan_with_two_shapes
    visit room_floor_plan_path(room)

    find("figure svg a[href='#{room_path(neighbour)}']").hover
    expect(card_for(neighbour)).to match_css("[data-highlighted]")
    find("h1").hover

    expect(page).to have_no_css("li[data-highlighted]")
  end

  it "highlights the card while its shape has keyboard focus" do
    room, neighbour = plan_with_two_shapes
    visit room_floor_plan_path(room)
    page.driver.browser.page.command("Emulation.setFocusEmulationEnabled", enabled: true)

    page.execute_script("document.querySelector(\"figure svg a[href='#{room_path(neighbour)}']\").focus()")

    expect(card_for(neighbour)).to match_css("[data-highlighted]")
  end
end
