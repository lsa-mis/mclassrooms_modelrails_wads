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

  it "highlights the card while the pointer is over its shape" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)

    find("figure svg a[href='#{room_path(neighbour)}']").hover

    expect(card_for(neighbour)).to match_css("[data-highlighted]")
    expect(page).to have_no_css("li[data-room-id='#{room.id}'][data-highlighted]", wait: 0)
  end

  it "stops highlighting the card when the pointer leaves the shape" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)

    find("figure svg a[href='#{room_path(neighbour)}']").hover
    expect(card_for(neighbour)).to match_css("[data-highlighted]")
    find("h1").hover

    expect(page).to have_no_css("li[data-highlighted]")
  end

  it "highlights the card while its shape has keyboard focus" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)
    page.driver.browser.page.command("Emulation.setFocusEmulationEnabled", enabled: true)

    page.execute_script("document.querySelector(\"figure svg a[href='#{room_path(neighbour)}']\").focus()")

    expect(card_for(neighbour)).to match_css("[data-highlighted]")
  end

  it "highlights the shape while the pointer is over its card" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)

    card_for(neighbour).find("h3").hover

    expect(find("figure svg a[href='#{room_path(neighbour)}']")).to match_css("[data-highlighted]")
    expect(page).to have_no_css("figure svg a[href='#{room_path(room)}'][data-highlighted]", wait: 0)
  end

  it "stops highlighting the shape when the pointer leaves its card" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)

    card_for(neighbour).find("h3").hover
    expect(find("figure svg a[href='#{room_path(neighbour)}']")).to match_css("[data-highlighted]")
    find("h1").hover

    expect(page).to have_no_css("figure svg a[data-highlighted]")
  end

  def with_hover_support(hover)
    page.execute_script("window.matchMedia = (query) => ({ matches: #{!hover} && query.includes('hover: none'), addEventListener() {}, removeEventListener() {} })")
  end

  def as_touch_screen = with_hover_support(false)

  def as_mouse = with_hover_support(true)

  it "previews a shape on the first tap and opens the room on the second" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)
    as_touch_screen

    find("figure svg a[href='#{room_path(neighbour)}']").click

    expect(page).to have_css("[role='status']", text: /1201.*Tap again to open/m)
    expect(card_for(neighbour)).to match_css("[data-highlighted]")
    expect(page).to have_current_path(building_floor_path(room.building, room.floor))

    find("figure svg a[href='#{room_path(neighbour)}']").click

    expect(page).to have_current_path(room_path(neighbour))
  end

  it "moves the preview when a different shape is tapped" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)
    as_touch_screen

    find("figure svg a[href='#{room_path(neighbour)}']").click
    find("figure svg a[href='#{room_path(room)}']").click

    expect(page).to have_css("[role='status']", text: /1200/)
    expect(page).to have_current_path(building_floor_path(room.building, room.floor))
  end

  it "opens the room on the first click with a mouse" do
    room, neighbour = plan_with_two_shapes
    visit building_floor_path(room.building, room.floor)
    as_mouse

    find("figure svg a[href='#{room_path(neighbour)}']").click

    expect(page).to have_current_path(room_path(neighbour))
  end

  it "keeps the plan wide enough to tap on a phone and lets it scroll sideways" do
    room, = plan_with_two_shapes
    page.current_window.resize_to(390, 900)
    visit building_floor_path(room.building, room.floor)

    expect(page.evaluate_script("document.querySelector('figure img').getBoundingClientRect().width")).to be >= 640
    expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= 390
    expect(page).to have_css("[data-plan-scroller][tabindex='0']")
  end
end
