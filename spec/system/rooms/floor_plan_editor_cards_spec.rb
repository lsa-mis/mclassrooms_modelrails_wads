require "rails_helper"

RSpec.describe "Floor plan shape editor cards", type: :system do
  def editor_with_three_rooms
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "mason-2.jpg", content_type: "image/jpeg")
    rooms = %w[1200 1201 1202].map do |number|
      create(:room, building: building, workspace: workspace, floor: floor, room_number: number, facility_code: "MAS#{number}")
    end
    hidden = create(:floor_plan_hotspot, floor: floor, room: rooms[0], confirmed: false, points: [ [ 5, 5 ], [ 45, 5 ], [ 45, 40 ], [ 5, 40 ] ])
    shown = create(:floor_plan_hotspot, floor: floor, room: rooms[1], confirmed: true, points: [ [ 55, 5 ], [ 95, 5 ], [ 95, 40 ], [ 55, 40 ] ])
    admin = create(:user)
    Membership.find_by!(user: admin, workspace: workspace).update!(role: Role.system_default!("admin"))
    sign_in_via_form(admin)
    visit edit_building_floor_path(rooms[2].building, rooms[2].floor)
    [ floor, rooms, hidden, shown ]
  end

  def shape_for(room) = find("svg polygon[data-hotspot-room-id='#{room.id}']")

  def mark_page
    page.execute_script("window.stayedOnPage = true")
  end

  def stayed_on_page? = page.evaluate_script("window.stayedOnPage === true")

  it "shows a card for every classroom on the floor with its approval status" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms

    expect(page).to have_css("li[data-room-id]", count: 3)
    expect(card_for(rooms[0])).to have_text(I18n.t("rooms.floor_plan.edit.unconfirmed"))
    expect(card_for(rooms[1])).to have_text(I18n.t("rooms.floor_plan.edit.confirmed"))
    expect(card_for(rooms[2])).to have_text(I18n.t("rooms.floor_plan.edit.no_shape"))
  end

  it "draws shapes that are shown to visitors differently from shapes that are not" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms

    expect(shape_for(rooms[0])["data-status"]).to eq("hidden")
    expect(shape_for(rooms[1])["data-status"]).to eq("shown")
  end

  it "shows a shape to visitors without reloading the page" do
    _floor, rooms, hidden, _shown = editor_with_three_rooms
    mark_page

    within(card_for(rooms[0])) { click_button I18n.t("rooms.floor_plan.edit.confirm") }

    expect(card_for(rooms[0])).to have_text(I18n.t("rooms.floor_plan.edit.confirmed"))
    expect(shape_for(rooms[0])["data-status"]).to eq("shown")
    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.updated"))
    expect(hidden.reload.confirmed).to be(true)
    expect(stayed_on_page?).to be(true)
  end

  it "removes a shape without reloading the page" do
    _floor, rooms, _hidden, shown = editor_with_three_rooms
    mark_page

    accept_confirm { within(card_for(rooms[1])) { click_button I18n.t("rooms.floor_plan.edit.delete") } }

    expect(card_for(rooms[1])).to have_text(I18n.t("rooms.floor_plan.edit.no_shape"))
    expect(page).to have_no_css("svg polygon[data-hotspot-room-id='#{rooms[1].id}']")
    expect(FloorPlanHotspot.exists?(shown.id)).to be(false)
    expect(stayed_on_page?).to be(true)
  end

  it "saves a drawn shape without reloading the page and clears the drawing" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms
    mark_page

    click_stage(20, 60)
    click_stage(60, 60)
    click_stage(60, 90)
    click_button I18n.t("rooms.floor_plan.edit.finish")
    select "1202 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    click_button I18n.t("rooms.floor_plan.edit.save")

    expect(card_for(rooms[2])).to have_text(I18n.t("rooms.floor_plan.edit.confirmed"))
    expect(shape_for(rooms[2])["data-status"]).to eq("shown")
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.finish"), disabled: true)
    expect(page).to have_no_css("[data-hotspot-editor-target='handles'] button")
    expect(stayed_on_page?).to be(true)
  end

  it "keeps a half-finished drawing and its room choice while another shape is confirmed" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms

    click_stage(20, 60)
    click_stage(60, 60)
    click_stage(60, 90)
    click_button I18n.t("rooms.floor_plan.edit.finish")
    select "1202 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    within(card_for(rooms[0])) { click_button I18n.t("rooms.floor_plan.edit.confirm") }
    expect(card_for(rooms[0])).to have_text(I18n.t("rooms.floor_plan.edit.confirmed"))

    expect(page).to have_select(I18n.t("rooms.floor_plan.edit.room_label"), selected: "1202 Mason Hall")
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.save"), disabled: false)
  end

  it "offers no save button when every classroom already has a shape" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms
    click_stage(20, 60)
    click_stage(60, 60)
    click_stage(60, 90)
    click_button I18n.t("rooms.floor_plan.edit.finish")
    select "1202 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    click_button I18n.t("rooms.floor_plan.edit.save")
    expect(card_for(rooms[2])).to have_text(I18n.t("rooms.floor_plan.edit.confirmed"))

    expect(page).to have_text(I18n.t("rooms.floor_plan.edit.no_free_rooms"))
    expect(page).to have_no_button(I18n.t("rooms.floor_plan.edit.save"))
  end

  it "keeps the drawn shape and says what is wrong when a save fails" do
    editor_with_three_rooms

    click_stage(20, 60)
    click_stage(60, 60)
    click_stage(60, 90)
    click_button I18n.t("rooms.floor_plan.edit.finish")
    click_button I18n.t("rooms.floor_plan.edit.save")

    expect(page).to have_css("[role='alert'], .alert", text: /room/i)
    expect(page).to have_css("[data-hotspot-editor-target='handles'] button", count: 3)
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.save"), disabled: false)
  end

  it "highlights a card while the pointer is over its shape" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms

    shape_for(rooms[1]).hover

    expect(card_for(rooms[1])).to match_css("[data-highlighted]")
    expect(page).to have_no_css("li[data-room-id='#{rooms[0].id}'][data-highlighted]", wait: 0)
  end

  it "highlights a shape while the pointer is over its card" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms

    card_for(rooms[0]).find("h3").hover

    expect(shape_for(rooms[0])).to match_css("[data-highlighted]")
    expect(page).to have_no_css("svg polygon[data-hotspot-room-id='#{rooms[1].id}'][data-highlighted]", wait: 0)
  end

  it "reshapes a shape from its card" do
    _floor, rooms, hidden, _shown = editor_with_three_rooms

    within(card_for(rooms[0])) { click_button I18n.t("rooms.floor_plan.edit.reshape") }
    find("[data-hotspot-editor-target='handles'] button[data-index='1']").send_keys(:right, :right)
    click_button I18n.t("rooms.floor_plan.edit.save_reshape")

    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.updated"))
    expect(hidden.reload.points[1]).to eq([ 47.0, 5 ])
  end

  it "shows every shape that needs review to visitors in one click without reloading" do
    _floor, rooms, hidden, _shown = editor_with_three_rooms
    mark_page

    accept_confirm { click_button I18n.t("rooms.floor_plan.edit.confirm_all", count: 1) }

    expect(card_for(rooms[0])).to have_text(I18n.t("rooms.floor_plan.edit.confirmed"))
    expect(shape_for(rooms[0])["data-status"]).to eq("shown")
    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.confirmed_all", count: 1))
    expect(page).to have_no_button(I18n.t("rooms.floor_plan.edit.confirm_all", count: 1))
    expect(hidden.reload.confirmed).to be(true)
    expect(stayed_on_page?).to be(true)
  end

  it "stops reshaping a shape that is deleted from its card" do
    _floor, rooms, _hidden, shown = editor_with_three_rooms

    within(card_for(rooms[1])) { click_button I18n.t("rooms.floor_plan.edit.reshape") }
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.cancel_reshape"))
    accept_confirm { within(card_for(rooms[1])) { click_button I18n.t("rooms.floor_plan.edit.delete") } }
    expect(card_for(rooms[1])).to have_text(I18n.t("rooms.floor_plan.edit.no_shape"))

    expect(page).to have_no_button(I18n.t("rooms.floor_plan.edit.save_reshape"))
    expect(page).to have_no_css("[data-hotspot-editor-target='handles'] button")
    expect(page).to have_css("select[name='floor_plan_hotspot[room_id]']")
    expect(FloorPlanHotspot.exists?(shown.id)).to be(false)
  end

  it "keeps the room chosen for a new shape when another shape is deleted" do
    _floor, rooms, _hidden, _shown = editor_with_three_rooms

    click_stage(20, 60)
    click_stage(60, 60)
    click_stage(60, 90)
    click_button I18n.t("rooms.floor_plan.edit.finish")
    select "1202 Mason Hall", from: I18n.t("rooms.floor_plan.edit.room_label")
    accept_confirm { within(card_for(rooms[1])) { click_button I18n.t("rooms.floor_plan.edit.delete") } }
    expect(card_for(rooms[1])).to have_text(I18n.t("rooms.floor_plan.edit.no_shape"))

    expect(page).to have_select(I18n.t("rooms.floor_plan.edit.room_label"), selected: "1202 Mason Hall")
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.save"), disabled: false)
  end

  it "traces shapes for the classrooms that have none, without reloading" do
    floor, rooms, _hidden, _shown = editor_with_three_rooms
    allow(FloorPlanTrace).to receive(:propose_for).with(floor) do
      [ floor.floor_plan_hotspots.create!(workspace: floor.workspace, room: rooms[2], confirmed: false, points: [ [ 10, 60 ], [ 40, 60 ], [ 40, 90 ], [ 10, 90 ] ]) ]
    end
    mark_page

    click_button I18n.t("rooms.floor_plan.edit.trace")

    expect(card_for(rooms[2])).to have_text(I18n.t("rooms.floor_plan.edit.unconfirmed"))
    expect(shape_for(rooms[2])["data-status"]).to eq("hidden")
    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.traced", count: 1))
    expect(page).to have_no_button(I18n.t("rooms.floor_plan.edit.trace"))
    expect(stayed_on_page?).to be(true)
  end

  it "explains when no shapes could be traced and changes nothing" do
    floor, rooms, _hidden, _shown = editor_with_three_rooms
    allow(FloorPlanTrace).to receive(:propose_for).with(floor).and_return([])

    click_button I18n.t("rooms.floor_plan.edit.trace")

    expect(page).to have_content(I18n.t("rooms.floor_plan.hotspots.nothing_traced"))
    expect(card_for(rooms[2])).to have_text(I18n.t("rooms.floor_plan.edit.no_shape"))
    expect(page).to have_button(I18n.t("rooms.floor_plan.edit.trace"))
  end
end
