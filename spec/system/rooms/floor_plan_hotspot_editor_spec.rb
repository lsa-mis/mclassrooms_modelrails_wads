require "rails_helper"

RSpec.describe "Floor plan shape editor", type: :system do
  def editor_scene
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "mason-2.jpg", content_type: "image/jpeg")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MAS1200")
    admin = create(:user)
    Membership.find_by!(user: admin, workspace: workspace).update!(role: Role.system_default!("admin"))
    sign_in_via_form(admin)
    [ floor, room ]
  end

  def stage_selector = "[data-hotspot-editor-target='stage']"

  def click_stage(x_pct, y_pct)
    width, height = page.evaluate_script("(function(r){ return [r.width, r.height] })(document.querySelector(\"#{stage_selector}\").getBoundingClientRect())")
    find(stage_selector).click(x: width * (x_pct - 50) / 100.0, y: height * (y_pct - 50) / 100.0)
  end

  it "draws a polygon by clicking corners and saves it for a room" do
    floor, room = editor_scene

    visit edit_room_floor_plan_path(room)
    click_stage(20, 20)
    click_stage(60, 20)
    click_stage(60, 60)
    click_stage(20, 60)
    find("[data-hotspot-editor-target='handles'] button[data-index='0']").click

    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.save"), disabled: false)
    select "1200 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    click_button I18n.t("rooms.floor_plan.edit.save")

    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.created"))
    points = floor.floor_plan_hotspots.sole.points
    expect(points.size).to eq(4)
    expect(points.first).to match([ be_within(2).of(20), be_within(2).of(20) ])
    expect(floor.floor_plan_hotspots.sole.room).to eq(room)
  end

  it "finishes a shape with the finish button once it has three corners" do
    floor, room = editor_scene

    visit edit_room_floor_plan_path(room)
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.finish"), disabled: true)
    click_stage(20, 20)
    click_stage(60, 20)
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.finish"), disabled: true)
    click_stage(60, 60)
    click_button I18n.t("rooms.floor_plan.edit.finish")

    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.save"), disabled: false)
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.finish"), disabled: true)
    select "1200 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    click_button I18n.t("rooms.floor_plan.edit.save")

    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.created"))
    expect(floor.floor_plan_hotspots.sole.points.size).to eq(3)
  end

  it "makes a four-corner shape from two clicks with the rectangle tool" do
    floor, room = editor_scene

    visit edit_room_floor_plan_path(room)
    click_button I18n.t("rooms.floor_plan.edit.tool_rectangle")
    click_stage(30, 30)
    click_stage(70, 55)
    select "1200 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    click_button I18n.t("rooms.floor_plan.edit.save")

    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.created"))
    expect(floor.floor_plan_hotspots.sole.points.size).to eq(4)
  end

  it "moves a corner with the arrow keys and saves the reshaped shape" do
    floor, room = editor_scene
    hotspot = create(:floor_plan_hotspot, floor: floor, room: room, points: [ [ 10, 10 ], [ 40, 10 ], [ 40, 30 ], [ 10, 30 ] ])

    visit edit_room_floor_plan_path(room)
    click_button I18n.t("rooms.floor_plan.edit.reshape")
    find("[data-hotspot-editor-target='handles'] button[data-index='1']").send_keys(:right, :right, :right)
    click_button I18n.t("rooms.floor_plan.edit.save_reshape")

    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.updated"))
    expect(hotspot.reload.points[1]).to eq([ 43.0, 10 ])
  end

  it "is accessible in both themes" do
    floor, room = editor_scene
    create(:floor_plan_hotspot, floor: floor, room: room, confirmed: false)
    axe_options = { runOnly: { type: "tag", values: [ "wcag2a", "wcag2aa", "wcag2aaa" ] } }

    visit edit_room_floor_plan_path(room)
    click_stage(20, 20)
    click_stage(60, 20)
    click_stage(60, 60)

    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
