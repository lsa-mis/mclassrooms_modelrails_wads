require "rails_helper"

RSpec.describe "Sync::RunPipeline full pipeline integration (Task 13)" do
  around do |example|
    original = %w[UM_API_BASE_URL UM_API_TOKEN_URL UM_API_CLIENT_ID UM_API_CLIENT_SECRET].index_with { |key| ENV[key] }

    ENV["UM_API_BASE_URL"] = UmApiStubs::DEFAULT_BASE_URL
    ENV["UM_API_TOKEN_URL"] = UmApiStubs::DEFAULT_TOKEN_URL
    ENV["UM_API_CLIENT_ID"] = "test-client"
    ENV["UM_API_CLIENT_SECRET"] = "test-secret"

    example.run

    original.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def run_pipeline(**) = Sync::RunPipeline.call(**)

  def phase_for(run, key) = run.sync_phases.find_by!(key: key)

  # ---- Stub helpers, one per endpoint family, composed by #stub_full_feed_set ----

  def stub_tokens
    stub_um_token(scope: "buildings")
    stub_um_token(scope: "department")
    stub_um_token(scope: "classrooms")
  end

  def stub_campuses_feed
    stub_um_get("/bf/Buildings/v2/Campuses", fixture: "fetch_all_campuses.json",
      query: { "$start_index" => "0", "$count" => "1000" })
  end

  def stub_buildings_feed
    stub_um_get("/bf/Buildings/v2/BuildingInfo", fixture: "building_info_page1.json",
      query: { "$start_index" => "0", "$count" => "1000" })
    stub_um_get("/bf/Buildings/v2/BuildingInfo", fixture: "building_info_page2.json",
      query: { "$start_index" => "1000", "$count" => "1000" })
  end

  def stub_departments_feed
    stub_um_get("/bf/Department/v2/DeptData", fixture: "departments.json",
      query: { "$start_index" => "0", "$count" => "1000" })
    stub_um_get("/bf/Department/v2/DeptData", fixture: "department_190100.json",
      query: { "DeptDescription" => "LSA - Chemistry" })
  end

  def stub_facility_ids_feed
    stub_um_get("/aa/ClassroomList/v2/Classrooms", fixture: "classroom_list_mlb_ah.json",
      query: { "$start_index" => "0", "$count" => "1000" })
  end

  def stub_characteristics_feed
    stub_um_get("/aa/ClassroomList/v2/Classrooms/MLB1200/Characteristics", fixture: "characteristics_MLB1200.json")
    stub_um_get("/aa/ClassroomList/v2/Classrooms/AH0100/Characteristics", fixture: "characteristics_AH0100.json")
  end

  def stub_contacts_feed
    stub_um_get("/aa/ClassroomList/v2/Classrooms/MLB1200/Contacts", fixture: "contacts_MLB1200.json")
    stub_um_get("/aa/ClassroomList/v2/Classrooms/AH0100/Contacts", fixture: "contacts_AH0100.json")
  end

  # The full endpoint set every one of the six core phases hits on a run
  # where MLB/AH are the only in-scope buildings. A single `stub_request`
  # registration matches an UNLIMITED number of requests (WebMock's default),
  # so calling this ONCE per example is enough even when a test invokes
  # Sync::RunPipeline.call twice (each call builds its OWN UmApi::Client,
  # Task 12, so tokens and every listing endpoint are legitimately re-fetched
  # — same stubs, matched again).
  def stub_full_feed_set
    stub_tokens
    stub_campuses_feed
    stub_buildings_feed
    stub_departments_feed
    stub_rooms_feed
    stub_facility_ids_feed
    stub_characteristics_feed
    stub_contacts_feed
  end

  describe "a full successful run against the complete fixture set" do
    it "runs the 6 core phases to success with plausible counters" do
      workspace = create(:workspace)
      Current.workspace = workspace
      # In scope for every example: only campus "100" (MLB/AH). DEDC
      # (campus "250", building_info_page2.json) is filtered out.
      create(:sync_scope_rule, workspace: workspace, rule_type: "campus_allow", value: "100")
      stub_full_feed_set

      run = run_pipeline

      expect(run).to be_succeeded
      expect(run.finished_at).to be_present
      expect(run.sync_phases.count).to eq(6)
      expect(run.sync_phases.pluck(:key)).to match_array(Sync::RunPipeline::CORE_PHASES.map { |phase_class| phase_class::KEY })
      expect(run.sync_phases.pluck(:status).uniq).to eq([ "succeeded" ])

      campuses = phase_for(run, "campuses")
      expect(campuses.counters).to include("created" => 2, "api_calls" => 1)
      expect(counter(campuses, :deleted)).to eq(0)

      buildings = phase_for(run, "buildings")
      expect(buildings.counters).to include("created" => 2, "api_calls" => 2)
      expect(counter(buildings, :updated)).to eq(0)

      rooms = phase_for(run, "rooms")
      expect(rooms.counters).to include("created" => 4, "api_calls" => 4)
      expect(counter(rooms, :deactivated)).to eq(0)

      # api_calls: 1 (facility list) + 1 (MLB1200's Characteristics) +
      # 1 (AH0100's Characteristics) = 3.
      facility_ids = phase_for(run, "facility_ids")
      expect(facility_ids.counters).to include("updated" => 2, "api_calls" => 3)
      expect(counter(facility_ids, :skipped)).to eq(0)

      characteristics = phase_for(run, "characteristics")
      expect(characteristics.counters).to include("added" => 6, "api_calls" => 0)
      expect(counter(characteristics, :removed)).to eq(0)

      contacts = phase_for(run, "contacts")
      expect(contacts.counters).to include("updated" => 2, "api_calls" => 2)
    end

    it "populates every model with the fixture-derived data (campuses/buildings/floors/units/rooms/characteristics/contacts)" do
      workspace = create(:workspace)
      Current.workspace = workspace
      # In scope for every example: only campus "100" (MLB/AH). DEDC
      # (campus "250", building_info_page2.json) is filtered out.
      create(:sync_scope_rule, workspace: workspace, rule_type: "campus_allow", value: "100")
      stub_full_feed_set

      run_pipeline

      expect(Campus.for_current_workspace.pluck(:code)).to contain_exactly("100", "250")

      expect(Building.for_current_workspace.pluck(:bldrecnbr)).to contain_exactly("1005046", "1005090")
      expect(Building.for_current_workspace.exists?(bldrecnbr: "1005200")).to be false # DEDC, campus 250, out of scope

      # Floors are created from room labels: MLB gives "1"/"B"/"3" (Office's
      # raw "03" normalized), AH gives "0".
      expect(Floor.for_current_workspace.count).to eq(4)

      # Every room's department group collapses to the ONE COLLEGE_OF_LSA
      # unit (German's bulk-preloaded dept, Chem-lab's dept via the
      # `?DeptDescription=` fallback, and Math's bulk-preloaded dept all
      # share the group code, Task 9's D10 keying rule).
      expect(Unit.for_current_workspace.count).to eq(1)
      unit = Unit.for_current_workspace.sole
      expect(unit.department_group).to eq("COLLEGE_OF_LSA")

      # ALL room types ingested (Task 9 / Brief §14.2), not just Classroom.
      expect(Room.for_current_workspace.pluck(:room_type))
        .to contain_exactly("Classroom", "Class Laboratory", "Office", "Classroom")

      german = Room.for_current_workspace.find_by!(rmrecnbr: "2005046")
      expect(german.facility_code).to eq("MLB1200")
      expect(german.facility_code_normalized).to eq("mlb1200")
      expect(german.instructional_seat_count).to eq(60)
      expect(german.unit).to eq(unit)
      expect(german.building).to eq(Building.for_current_workspace.find_by!(bldrecnbr: "1005046"))

      office = Room.for_current_workspace.find_by!(rmrecnbr: "2005048")
      expect(office.room_type).to eq("Office")
      expect(office.unit_id).to be_nil # blank department name -> admin-only, no unit (Brief §14.1)

      # Characteristics normalize their short_code through the shared
      # CodeNormalizer (downcase, strip non-alphanumeric): "Whtbrd>25" ->
      # "whtbrd25". `code` is Chrstc.to_s (an int in the real feed).
      expect(german.room_characteristics.pluck(:short_code)).to contain_exactly("instrcomp", "lecturecap", "whtbrd25")
      expect(german.room_characteristics.find_by!(code: "103").short_code).to eq("whtbrd25")

      math = Room.for_current_workspace.find_by!(rmrecnbr: "2005090")
      expect(math.facility_code).to eq("AH0100")
      expect(math.room_contact.scheduling_name).to eq("Angell Hall Scheduling")
      expect(german.room_contact.scheduling_name).to eq("LSA Classroom Scheduling")
      expect(german.room_contact.support_phone).to be_nil # space-padded (" ") coerced, never stored as-is
    end

    it "recomputes Setting.capacity_filter_max from the ingested seat counts (D12)" do
      workspace = create(:workspace)
      Current.workspace = workspace
      # In scope for every example: only campus "100" (MLB/AH). DEDC
      # (campus "250", building_info_page2.json) is filtered out.
      create(:sync_scope_rule, workspace: workspace, rule_type: "campus_allow", value: "100")
      stub_full_feed_set

      run_pipeline

      # ceil(60 / 25.0) * 25 = 75 (German's 60 seats via MLB1200; Math's 0
      # seats via AH0100 fails Room.classroom's `instructional_seat_count:
      # 2..` floor and never contributes to the max).
      expect(Setting.capacity_filter_max).to eq(75)
    end
  end

  describe "stale room deactivation preserves hidden_at (D6), and a second run is idempotent" do
    it "deactivates a pre-existing out-of-feed room while keeping hidden_at, then creates nothing new on re-run" do
      # Pre-seed the MLB building itself (simulating "yesterday's data") so
      # Sync::UpdateBuildings UPDATES it in place instead of creating it, and
      # so the stale room below belongs to a building Sync::UpdateRooms
      # actually walks (any building not in the feed would make this
      # spec require a rooms-feed stub of its own).
      workspace = create(:workspace)
      Current.workspace = workspace
      # In scope for every example: only campus "100" (MLB/AH). DEDC
      # (campus "250", building_info_page2.json) is filtered out.
      create(:sync_scope_rule, workspace: workspace, rule_type: "campus_allow", value: "100")
      mlb_building = create(:building, workspace: workspace, bldrecnbr: "1005046", name: "Old MLB Name")
      stale_room = create(:room, :hidden, workspace: workspace, building: mlb_building,
        rmrecnbr: "9999999", facility_code: nil, in_feed: true)
      original_hidden_at = stale_room.hidden_at
      stub_full_feed_set

      run1 = run_pipeline

      expect(run1).to be_succeeded
      expect(stale_room.reload.in_feed).to be false
      expect(stale_room.hidden_at).to be_within(1.second).of(original_hidden_at)
      expect(phase_for(run1, "rooms").warnings).to be_empty # deactivation itself isn't warned; only the empty-feed guard warns

      run2 = run_pipeline

      expect(run2).to be_succeeded
      expect(run2.id).not_to eq(run1.id)
      expect(run2.sync_phases.count).to eq(6)
      expect(run2.sync_phases.pluck(:status).uniq).to eq([ "succeeded" ])

      # 0 created anywhere, and no unexpected reactivation/deactivation churn.
      Sync::RunPipeline::CORE_PHASES.each do |phase_class|
        expect(counter(phase_for(run2, phase_class::KEY), :created)).to eq(0)
      end
      expect(counter(phase_for(run2, "buildings"), :updated)).to eq(0)
      expect(counter(phase_for(run2, "rooms"), :updated)).to eq(0)
      expect(counter(phase_for(run2, "facility_ids"), :updated)).to eq(0)
      expect(counter(phase_for(run2, "facility_ids"), :cleared)).to eq(0)
      expect(counter(phase_for(run2, "characteristics"), :added)).to eq(0)
      expect(counter(phase_for(run2, "characteristics"), :removed)).to eq(0)
      expect(counter(phase_for(run2, "contacts"), :updated)).to eq(0)

      expect(stale_room.reload.in_feed).to be false # still deactivated, not reactivated
      expect(stale_room.hidden_at).to be_within(1.second).of(original_hidden_at)
      expect(Room.for_current_workspace.count).to eq(5) # 4 real feed rooms + the 1 permanently-stale room
      expect(Campus.for_current_workspace.count).to eq(2)
      expect(Building.for_current_workspace.count).to eq(2)
    end
  end

  describe "dry run writes no destructive changes anywhere in the pipeline" do
    it "completes successfully while hard-deletes, deactivations, and clears/removals are all previewed, not executed" do
      # One stale, unreferenced Campus — would normally be hard-deleted
      # (Task 7, the sync's ONE hard-delete).
      workspace = create(:workspace)
      Current.workspace = workspace
      # In scope for every example: only campus "100" (MLB/AH). DEDC
      # (campus "250", building_info_page2.json) is filtered out.
      create(:sync_scope_rule, workspace: workspace, rule_type: "campus_allow", value: "100")
      create(:campus, workspace: workspace, code: "999", description: "Retired Campus")

      # Pre-seed MLB (see the idempotency example above for why) plus three
      # rooms exercising every OTHER destructive sweep in the pipeline:
      mlb_building = create(:building, workspace: workspace, bldrecnbr: "1005046", name: "Old MLB Name")
      stale_room = create(:room, workspace: workspace, building: mlb_building,
        rmrecnbr: "9999997", facility_code: nil, in_feed: true) # rooms: would-deactivate
      stale_facility_room = create(:room, workspace: workspace, building: mlb_building,
        rmrecnbr: "8888888", facility_code: "OLD8888", in_feed: true) # facility_ids: would-clear
      german_room = create(:room, workspace: workspace, building: mlb_building,
        rmrecnbr: "2005046", facility_code: "MLB1200", in_feed: true) # the REAL feed row for this rmrecnbr
      departed_characteristic = create(:room_characteristic, workspace: workspace, room: german_room,
        code: "OLDCHAR", short_code: "oldchar") # characteristics: would-remove

      stub_full_feed_set
      # stale_facility_room's "OLD8888" facility_code is NOT cleared under
      # dry-run (that's the behavior under test), so it's still a
      # facility-coded room when Characteristics/Contacts iterate
      # `Room.where.not(facility_code: nil)` later in the same run.
      stub_um_get("/aa/ClassroomList/v2/Classrooms/OLD8888/Characteristics", fixture: "characteristics_empty.json")
      stub_um_get("/aa/ClassroomList/v2/Classrooms/OLD8888/Contacts", fixture: "contacts_MLB1200.json")

      run = Sync::RunPipeline.call(dry_run: true)

      expect(run).to be_succeeded
      expect(run).to be_dry_run
      expect(run.sync_phases.count).to eq(6)
      expect(run.sync_phases.pluck(:status).uniq).to eq([ "succeeded" ])

      # Nothing destructive actually happened...
      expect(Campus.for_current_workspace.exists?(code: "999")).to be true
      expect(stale_room.reload.in_feed).to be true
      expect(stale_facility_room.reload.facility_code).to eq("OLD8888")
      expect(stale_facility_room.reload.in_feed).to be true
      expect(RoomCharacteristic.exists?(departed_characteristic.id)).to be true

      # ...but every preview is still reported in counters/warnings.
      expect(counter(phase_for(run, "campuses"), :deleted)).to eq(1)

      rooms_phase = phase_for(run, "rooms")
      expect(counter(rooms_phase, :deactivated)).to eq(2) # stale_room + stale_facility_room
      expect(rooms_phase.warnings).to include(a_string_matching(/9999997/))

      facility_ids_phase = phase_for(run, "facility_ids")
      expect(counter(facility_ids_phase, :cleared)).to eq(1)
      expect(facility_ids_phase.warnings).to include(a_string_matching(/8888888/))

      characteristics_phase = phase_for(run, "characteristics")
      expect(counter(characteristics_phase, :removed)).to eq(1)
      expect(characteristics_phase.warnings).to include(a_string_matching(/OLDCHAR/))

      # Dry-run still upserts (routine, non-destructive, per BasePhase's
      # contract) — the German room's real characteristics from the feed ARE
      # created even though nothing already on file was removed.
      expect(RoomCharacteristic.where(room: german_room, code: "101")).to exist
    end
  end
end
