require "rails_helper"

RSpec.describe RoomSearch do
  include ClassroomBuilders

  it "combines building, capacity and characteristic filters" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    expect(described_class.new(building: "Mason", capacity_min: "40",
                               characteristics: %w[LectureCap]).results).to contain_exactly(big)
  end

  it "requires ALL selected characteristics (AND semantics)" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    expect(described_class.new(characteristics: %w[LectureCap InstrComp]).results)
      .to contain_exactly(big) # small: LectureCap only; aud: InstrComp only
  end

  it "treats 0 and the capacity bound as unbounded and drops them from the summary" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    allow(Setting).to receive(:capacity_filter_max).and_return(300)
    search = described_class.new(capacity_min: "0", capacity_max: "300")
    expect(search.results).to match_array([ big, small, aud ])
    expect(search.summary).to eq("")
  end

  it "matches normalized facility codes on the room-name filter" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    expect(described_class.new(room: "mas1200").results).to contain_exactly(big)
  end

  it "sorts lettered floors before numeric (each natural), then room number naturally" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    f_b, f_m, f2, f10 = %w[B M 2 10].map { |l| create(:floor, building: mason, label: l) }
    expected = [ [ "9", f_b ], [ "80", f_b ], [ "7", f_m ], [ "5", f2 ], [ "3", f10 ] ]
      .map { |num, fl| classroom(mason, num, 10, floor: fl) }
    expect(described_class.new({}).results.where(floor: [ f_b, f_m, f2, f10 ]).to_a).to eq(expected)
  end

  it "natural-sorts multi-character lettered floors within a prefix (B2 before B10), then the numeric bucket" do
    # Teeth: under a plain `floors.label COLLATE NOCASE` lettered tiebreak this
    # sorts B, B10, B2, M (alphabetical). The lettered bucket must split into
    # (alpha prefix, trailing digits as integer), all in SQL — not Ruby.
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    floors = %w[B B2 B10 M 1 2 10].map { |l| create(:floor, building: mason, label: l) }
    floors.each { |fl| classroom(mason, "100", 10, floor: fl) }
    result = described_class.new({}).results.where(floor: floors).to_a
    expect(result.map(&:floor)).to eq(floors)
  end

  it "matches a nickname via case/whitespace-insensitive substring" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    room = classroom(mason, "3005", 50)
    room.update!(nickname: "Grand Aud")
    expect(described_class.new(room: "grand aud").results).to contain_exactly(room)
  end

  describe "#per_page" do
    it "defaults to 30 when absent" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new({}).per_page).to eq(30)
    end

    it "clamps an oversized value to the 100 max" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(per: "500").per_page).to eq(100)
    end

    it "falls back to the default for a non-positive value" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(per: "-1").per_page).to eq(30)
    end
  end

  it "filters by building name alone" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    expect(described_class.new(building: "Angell").results).to contain_exactly(aud)
  end

  # Redesign (2026-07 sprint): the form's single search box sends `q`, which
  # matches EITHER a building name or a room (FTS/facility-code/nickname) —
  # the union, not the intersection, so one box serves both mental models.
  describe "saved filter" do
    it "narrows to the user's saved rooms" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      user = create(:user)
      SavedRoom.create!(user: user, room: big, workspace: big.workspace)
      expect(described_class.new(saved: "1", saved_for: user).results).to contain_exactly(big)
    end

    it "composes with other filters" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      user = create(:user)
      SavedRoom.create!(user: user, room: big, workspace: big.workspace)
      SavedRoom.create!(user: user, room: small, workspace: small.workspace)
      expect(described_class.new(saved: "1", saved_for: user, capacity_min: "40").results)
        .to contain_exactly(big)
    end

    it "is inert without a user" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(saved: "1").results).to match_array([ big, small, aud ])
    end

    it "appears in the summary" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      user = create(:user)
      expect(described_class.new(saved: "1", saved_for: user).summary)
        .to include(I18n.t("rooms.index.summary.saved"))
    end
  end

  describe "merged q param" do
    it "matches rooms by building name" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(q: "Mason").results).to contain_exactly(big, small)
    end

    it "matches a room by facility code when no building matches" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(q: "mas1200").results).to contain_exactly(big)
    end

    it "matches a room by nickname" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      aud.update!(nickname: "Grand Aud")
      expect(described_class.new(q: "grand aud").results).to contain_exactly(aud)
    end

    it "composes with other filters" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(q: "Mason", capacity_min: "40").results).to contain_exactly(big)
    end

    it "appears in the summary" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(q: "Mason").summary).to include("Mason")
    end

    it "does not filter when blank" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      expect(described_class.new(q: "  ").results).to contain_exactly(big, small, aud)
    end
  end

  it "filters by unit_id alone" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    unit_a = create(:unit, workspace: mason.workspace)
    unit_b = create(:unit, workspace: mason.workspace)
    big.update!(unit: unit_a)
    small.update!(unit: unit_b)
    expect(described_class.new(unit_id: unit_a.id).results).to contain_exactly(big)
  end

  it "returns all rooms in the base scope, sorted by default, when no filters are given" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    expect(described_class.new({}).results).to contain_exactly(big, small, aud)
  end

  it "sorts by capacity ascending or descending when requested" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    ids = [ big.id, small.id, aud.id ]
    expect(described_class.new(sort: "capacity_asc").results.where(id: ids).to_a).to eq([ small, big, aud ])
    expect(described_class.new(sort: "capacity_desc").results.where(id: ids).to_a).to eq([ aud, big, small ])
  end

  it "applies the sort in SQL (composes with LIMIT/OFFSET pagination), not a post-fetch Ruby sort" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    sql = described_class.new({}).results.to_sql
    expect(sql).to match(/ORDER BY/i)
    expect(sql).to include("buildings")
  end

  it "produces a human-readable summary line combining multiple active filters" do
    mason = create(:building, name: "Mason Hall")
    angell = create(:building, name: "Angell Hall")
    big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
    small = classroom(mason, "2330", 20, codes: %w[LectureCap])
    aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
    allow(Setting).to receive(:capacity_filter_max).and_return(150)
    search = described_class.new(building: "Mason", capacity_min: "40", capacity_max: "100",
                                  characteristics: %w[LectureCap])
    # "LectureCap" (the label CharacteristicFilterGroups.label_for now resolves via
    # CharacteristicDisplayRule/RoomCharacteristic, Task 3) — not the raw normalized
    # short_code "lecturecap" the Task-2 identity stub returned before Task 3 landed.
    expect(search.summary).to eq("Building: Mason, Capacity: 40-100, Filters: LectureCap")
  end

  describe ".unit_options" do
    it "returns distinct units present in listed classrooms, sorted by display name" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      zeta  = create(:unit, workspace: mason.workspace, department_group: "ZZZ", description: "Zeta Unit")
      alpha = create(:unit, workspace: mason.workspace, department_group: "AAA", description: "Alpha Unit")
      big.update!(unit: zeta)
      small.update!(unit: alpha)
      expect(described_class.unit_options).to eq([ alpha, zeta ])
    end
  end

  # Taxonomy phase 3 (2026-07-12 sprint, approved): merged filter tokens.
  # One user-facing question ("can I move the furniture?") maps to several
  # vendor codes; a token expands to OR within its member codes while still
  # ANDing against every other selection. Raw member codes keep working so
  # pre-merge shared URLs never break.
  describe "merged characteristic tokens" do
    it "matches rooms having ANY member code of the token (OR within)" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      tablet = classroom(mason, "4100", 30, codes: %w[MoveTablet])
      movable = classroom(mason, "4200", 40, codes: %w[TablesMov LectureCap])
      fixed = classroom(mason, "4300", 50, codes: %w[TablesFix])
      expect(described_class.new(characteristics: %w[movableseating]).results)
        .to contain_exactly(tablet, movable)
    end

    it "still requires every OTHER selection alongside a token (AND across)" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      tablet = classroom(mason, "4100", 30, codes: %w[MoveTablet])
      movable = classroom(mason, "4200", 40, codes: %w[TablesMov LectureCap])
      fixed = classroom(mason, "4300", 50, codes: %w[TablesFix])
      expect(described_class.new(characteristics: %w[movableseating LectureCap]).results)
        .to contain_exactly(movable)
    end

    it "keeps raw member codes working standalone (pre-merge URLs)" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      tablet = classroom(mason, "4100", 30, codes: %w[MoveTablet])
      movable = classroom(mason, "4200", 40, codes: %w[TablesMov LectureCap])
      fixed = classroom(mason, "4300", 50, codes: %w[TablesFix])
      expect(described_class.new(characteristics: %w[MoveTablet]).results)
        .to contain_exactly(tablet)
    end

    it "merges tiered floors and auditorium seating under one token" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      tablet = classroom(mason, "4100", 30, codes: %w[MoveTablet])
      movable = classroom(mason, "4200", 40, codes: %w[TablesMov LectureCap])
      fixed = classroom(mason, "4300", 50, codes: %w[TablesFix])
      tiered = classroom(angell, "5000", 100, codes: %w[FloorTier])
      sloped = classroom(angell, "5100", 200, codes: %w[AudSeat])

      expect(described_class.new(characteristics: %w[tieredraked]).results)
        .to contain_exactly(tiered, sloped)
    end

    it "labels tokens in the summary through the locale override map" do
      mason = create(:building, name: "Mason Hall")
      angell = create(:building, name: "Angell Hall")
      big = classroom(mason, "1200", 80, codes: %w[LectureCap InstrComp])
      small = classroom(mason, "2330", 20, codes: %w[LectureCap])
      aud = classroom(angell, "3000", 300, codes: %w[InstrComp])
      tablet = classroom(mason, "4100", 30, codes: %w[MoveTablet])
      movable = classroom(mason, "4200", 40, codes: %w[TablesMov LectureCap])
      fixed = classroom(mason, "4300", 50, codes: %w[TablesFix])
      expect(described_class.new(characteristics: %w[movableseating]).summary)
        .to include("Movable seating")
    end
  end
end
