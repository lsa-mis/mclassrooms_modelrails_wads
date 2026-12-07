require "rails_helper"

# MiClassrooms Phase 4 Task 6 (Brief §5.3): full system-spec coverage for the
# floor-plan view — the plan-image case (breadcrumb, h1, plan figure,
# same-floor room list with the current-room badge) and the graceful
# empty-state case (D10: no plan uploaded yet), each swept for axe-AAA in
# both themes. Mirrors spec/system/rooms/show_spec.rb's tenancy setup:
# shared-posture stub + workspace-scoped building/room fixtures +
# sign_in_via_form.
RSpec.describe "Room floor plan", type: :system do
  # Auto-joins `workspace` (the :shared posture stubbed above is already
  # active by the time this runs) under TenancyConfig.shared_join_role.
  # Scoped to the full WCAG 2.2 conformance set (A + AA + AAA, matches
  # show_spec.rb). wcag2aaa alone only covers axe's 3 AAA-only rules;
  # baseline rules (label, button-name, image-alt, aria-prohibited-attr,
  # etc.) are tagged wcag2a/wcag2aa. See find_a_room_spec.rb and
  # show_spec.rb's comment on the real aria-prohibited-attr fix this
  # surfaced in shared/_toasts.html.erb.
  it "renders the plan image, breadcrumb, and same-floor room list accessibly in both themes" do
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
           facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
    other_room_on_floor = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1201",
           facility_code: "MAS1201", instructional_seat_count: 30)
    user = create(:user)
      sign_in_via_form(user)
    axe_options = { runOnly: { type: "tag", values: [ "wcag2a", "wcag2aa", "wcag2aaa" ] } }
    floor.plan.attach(io: file_fixture("room.jpg").open,
                       filename: "mason-2.jpg", content_type: "image/jpeg")

    visit room_floor_plan_path(room)

    expect(page).to have_selector(
      "h1", text: I18n.t("rooms.floor_plan.title", building: building.display_name, floor: floor.label)
    )
    expect(page).to have_link("1200 Mason Hall", href: room_path(room))
    expect(page).to have_content("1201 Mason Hall")
    expect(page).to have_no_css("li[data-room-id] [aria-current], figure [aria-current]", visible: :all)

    expect(page).to have_css("figure img")
    expect(page.find("figure img")["alt"]).to eq(floor.alt_for(:plan))

    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end

  it "opens a room from its shape on the plan, accessibly in both themes" do
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MAS1200")
    neighbour = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1201", facility_code: "MAS1201")
    create(:floor_plan_hotspot, floor: floor, room: room, points: [ [ 5, 5 ], [ 45, 5 ], [ 45, 40 ], [ 5, 40 ] ])
    create(:floor_plan_hotspot, floor: floor, room: neighbour, points: [ [ 55, 5 ], [ 95, 5 ], [ 95, 40 ], [ 55, 40 ] ])
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "mason-2.jpg", content_type: "image/jpeg")
    sign_in_via_form(create(:user))
    axe_options = { runOnly: { type: "tag", values: [ "wcag2a", "wcag2aa", "wcag2aaa" ] } }

    visit room_floor_plan_path(room)

    expect(page).to have_css("figure svg a", count: 2)
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"

    page.find("figure svg a[href='#{room_path(neighbour)}']").click

    expect(page).to have_current_path(room_path(neighbour))
  end

  it "renders the no-plan empty state accessibly in both themes" do
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
           facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
    other_room_on_floor = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1201",
           facility_code: "MAS1201", instructional_seat_count: 30)
    user = create(:user)
      sign_in_via_form(user)
    axe_options = { runOnly: { type: "tag", values: [ "wcag2a", "wcag2aa", "wcag2aaa" ] } }
    visit room_floor_plan_path(room)

    expect(page).to have_no_css("figure img")
    expect(page).to have_content(I18n.t("rooms.floor_plan.no_plan"))
    expect(page).to have_content("1201 Mason Hall")

    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
