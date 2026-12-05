require "rails_helper"

RSpec.describe Room, type: :model do
  it_behaves_like "a tenanted directory record", :room

  it "requires a unique rmrecnbr" do
    expect(build(:room, rmrecnbr: create(:room).rmrecnbr)).not_to be_valid
  end

  it "enforces rmrecnbr uniqueness globally, even across workspaces" do
    # Deliberate divergence from Campus/Unit: rmrecnbr is a U-M-wide natural
    # key (like Building's bldrecnbr), so uniqueness is NOT workspace-scoped.
    # Each room gets an explicit building so room + building share a tenant:
    # overriding :workspace alone leaves the factory's auto-built building in
    # a different workspace — a state impossible in production.
    original_building  = create(:building, workspace: create(:workspace))
    duplicate_building = create(:building, workspace: create(:workspace))
    create(:room, building: original_building, rmrecnbr: "2900001")
    duplicate = build(:room, building: duplicate_building, rmrecnbr: "2900001")

    expect(duplicate.workspace).not_to eq(original_building.workspace)
    expect(duplicate).not_to be_valid
    expect(duplicate.errors[:rmrecnbr]).not_to be_empty
  end

  describe "#to_param" do
    it "routes by the stable rmrecnbr natural key, not the serial id" do
      # rmrecnbr is the U-M-wide, unique, non-null natural key (see above), so
      # room URLs (/rooms/:id) are stable and meaningful instead of exposing an
      # internal auto-increment. RoomsController#set_room finds by rmrecnbr to
      # match.
      room = build(:room, rmrecnbr: "2900042")
      expect(room.to_param).to eq("2900042")
    end
  end

  describe "associations" do
    it "requires a building" do
      expect(build(:room, building: nil, workspace: create(:workspace), building_name: "Modern Languages"))
        .not_to be_valid
    end

    it "does not require a floor, campus, or unit" do
      expect(build(:room, floor: nil, campus: nil, unit: nil)).to be_valid
    end

    it "owns its stills through #gallery" do
      room = create(:room)
      asset = create(:media_asset, owner: room, workspace: room.workspace)

      expect(room.gallery).to include(asset)
    end

    it "no longer has a photo slot" do
      expect(Room.new).not_to respond_to(:photo)
      expect(Room.describable_slots.keys).to match_array(%i[panorama seating_chart])
    end
  end

  describe ".classroom (D8)" do
    it "includes only Classroom-typed rooms with a facility code and >1 seat" do
      classroom = create(:room)
      create(:room, room_type: "Class Laboratory")
      create(:room, facility_code: nil)
      create(:room, instructional_seat_count: 1)
      create(:room, instructional_seat_count: nil)
      expect(Room.classroom).to contain_exactly(classroom)
    end

    it "includes a room with exactly 2 seats (lower boundary)" do
      classroom = create(:room, instructional_seat_count: 2)
      expect(Room.classroom).to include(classroom)
    end

    it "includes a room with a blank (not nil) facility code" do
      # The rule is literally facility_code IS NOT NULL (D8) — a blank string
      # still passes; only NULL is excluded. Pinned so a future refactor to
      # `facility_code.blank?` semantics is a deliberate change, not a slip.
      classroom = create(:room, facility_code: "")
      expect(Room.classroom).to include(classroom)
    end
  end

  describe ".with_all_characteristics (D8)" do
    it "matches a room with all given short_codes but not a room with only one" do
      both = create(:room)
      create(:room_characteristic, room: both, short_code: "InstrComp")
      create(:room_characteristic, room: both, short_code: "LectureCap")

      one = create(:room)
      create(:room_characteristic, room: one, short_code: "InstrComp")

      expect(Room.with_all_characteristics(%w[InstrComp LectureCap])).to contain_exactly(both)
    end

    it "does not double-count when a room has two rows for the same short_code under different codes" do
      # Natural key is (room_id, code), not (room_id, short_code) — the feed
      # can legitimately produce two rows that share a short_code. Without
      # COUNT(DISTINCT short_code), the join would over-count rows and this
      # room would still match, but for the wrong reason; pinning the
      # DISTINCT so the count reflects distinct short_codes, not rows.
      room = create(:room)
      create(:room_characteristic, room: room, code: "201", short_code: "InstrComp")
      create(:room_characteristic, room: room, code: "205", short_code: "InstrComp")
      create(:room_characteristic, room: room, code: "301", short_code: "LectureCap")

      expect(Room.with_all_characteristics(%w[InstrComp LectureCap])).to contain_exactly(room)
    end

    it "does not inflate the required count when the query itself repeats a short_code" do
      room = create(:room)
      create(:room_characteristic, room: room, short_code: "InstrComp")
      create(:room_characteristic, room: room, short_code: "LectureCap")

      expect(Room.with_all_characteristics(%w[InstrComp InstrComp LectureCap])).to contain_exactly(room)
    end

    it "returns all rooms when given an empty array" do
      room = create(:room)
      expect(Room.with_all_characteristics([])).to contain_exactly(room)
    end

    it "composes with .classroom.listed" do
      matching = create(:room)
      create(:room_characteristic, room: matching, short_code: "InstrComp")
      create(:room_characteristic, room: matching, short_code: "LectureCap")

      non_classroom = create(:room, room_type: "Class Laboratory")
      create(:room_characteristic, room: non_classroom, short_code: "InstrComp")
      create(:room_characteristic, room: non_classroom, short_code: "LectureCap")

      partial = create(:room)
      create(:room_characteristic, room: partial, short_code: "InstrComp")

      expect(Room.classroom.listed.with_all_characteristics(%w[InstrComp LectureCap]))
        .to contain_exactly(matching)
    end
  end

  describe "visibility (D6)" do
    it "lists a room iff in_feed AND hidden_at IS NULL, composing with .classroom" do
      listed   = create(:room)
      hidden   = create(:room, :hidden)
      departed = create(:room, in_feed: false)
      expect(Room.listed).to contain_exactly(listed)
      expect(Room.hidden).to contain_exactly(hidden)
      expect(Room.not_in_feed).to contain_exactly(departed)
      expect(Room.classroom.listed).to contain_exactly(listed)  # Find-a-Room base
    end
  end

  describe "facility code normalization" do
    it "normalizes on save and resolves any casing/spacing" do
      room = create(:room, facility_code: "MLB 1200")
      expect(room.facility_code_normalized).to eq("mlb1200")
      expect(Room.find_by_facility_code("mlb-1200")).to eq(room)
      expect(Room.find_by_facility_code("nope999")).to be_nil
      expect(Room.find_by_facility_code(nil)).to be_nil
    end

    it "normalizes hyphenated, mixed-case codes like Aud-3" do
      room = create(:room, facility_code: "Aud-3")
      expect(room.facility_code_normalized).to eq("aud3")
      expect(Room.find_by_facility_code("AUD 3")).to eq(room)
    end
  end

  describe "#display_name" do
    it "is facility code, en-dash nickname when present, building+number fallback" do
      expect(build(:room, facility_code: "MLB1200", nickname: nil).display_name).to eq("MLB1200")
      expect(build(:room, facility_code: "MLB1200", nickname: "Aud 3").display_name).to eq("MLB1200 – Aud 3")
      expect(build(:room, facility_code: nil, nickname: nil, building_name: "Modern Languages",
                   room_number: "1200").display_name).to eq("Modern Languages 1200")
    end
  end

  describe ".search_name (D3 — FTS5)" do
    it "finds a room by facility code prefix, case-insensitively" do
      room = create(:room, facility_code: "MLB1200")
      expect(Room.search_name("mlb")).to contain_exactly(room)
      expect(Room.search_name("MLB")).to contain_exactly(room)
    end

    it "matches on nickname, room number, rmrecnbr, and building name" do
      room = create(:room, nickname: "Aud 3", room_number: "1200", rmrecnbr: "2900123",
                            building_name: "Mason Hall")
      expect(Room.search_name("aud")).to contain_exactly(room)
      expect(Room.search_name("1200")).to contain_exactly(room)
      expect(Room.search_name("2900123")).to contain_exactly(room)
      expect(Room.search_name("maso")).to contain_exactly(room)
    end

    it "re-indexes on update: a renamed nickname stops matching the old term" do
      room = create(:room, nickname: "Old Name")
      expect(Room.search_name("old")).to contain_exactly(room)
      room.update!(nickname: "New Name")
      expect(Room.search_name("old")).to be_empty
      expect(Room.search_name("new")).to contain_exactly(room)
    end

    it "leaves the index alone when a save changes nothing it indexes" do
      room = create(:room, nickname: "Aud 3")
      Room.connection.execute("DELETE FROM #{Room::SEARCH_INDEX_TABLE} WHERE rowid = #{room.id}")

      room.update!(instructional_seat_count: room.instructional_seat_count + 1)
      expect(Room.search_name("aud")).to be_empty

      room.update!(building_name: "Mason Hall")
      expect(Room.search_name("maso")).to contain_exactly(room)
    end

    it "drops a room from the index when it is destroyed" do
      room = create(:room, facility_code: "MLB1200")
      expect { room.destroy! }.to change(Room, :count).by(-1)
      expect(Room.search_name("mlb")).to be_empty
    end

    it "cascades destroy to every satellite when real rows are attached" do
      # Route each satellite's tenant through the room (rooms-factory landmine:
      # overriding :workspace alone leaves auto-built parents in another tenant).
      room = create(:room, facility_code: "MLB1200")
      create(:room_contact, room: room)
      create(:media_asset, owner: room)
      create(:availability_block, room: room)
      create(:room_characteristic, room: room)
      create(:note, notable: room, workspace: room.workspace)

      aggregate_failures do
        expect { room.destroy! }
          .to change(Room, :count).by(-1)
          .and change(RoomContact, :count).by(-1)
          .and change(MediaAsset, :count).by(-1)
          .and change(AvailabilityBlock, :count).by(-1)
          .and change(RoomCharacteristic, :count).by(-1)
          .and change(Note, :count).by(-1)
      end
    end

    it "composes with other scopes, e.g. .classroom.listed" do
      matching = create(:room, facility_code: "MLB1200")
      create(:room, facility_code: "MLB1300", room_type: "Office")
      create(:room, :hidden, facility_code: "MLB1400")
      expect(Room.classroom.listed.search_name("mlb")).to contain_exactly(matching)
    end

    it "returns Room.none for a blank query" do
      create(:room, facility_code: "MLB1200")
      expect(Room.search_name("")).to be_empty
      expect(Room.search_name(nil)).to be_empty
      expect(Room.search_name("   ")).to be_empty
    end

    it "does not raise or inject FTS5 syntax on hostile input" do
      create(:room, facility_code: "MLB1200")
      expect { Room.search_name(%q("mlb OR *)) }.not_to raise_error
      expect { Room.search_name("mlb*") }.not_to raise_error
      expect { Room.search_name("mlb-1200") }.not_to raise_error
      expect { Room.search_name("café") }.not_to raise_error
      expect { Room.search_name(%q(" UNION SELECT * FROM users--)) }.not_to raise_error
      # Tokens are reduced to bare [[:alnum:]] runs before being re-quoted, so
      # stray quotes/asterisks/SQL keywords never reach FTS5 as live syntax —
      # "OR"/"*" here are inert literal search terms, not boolean operators,
      # so this does NOT behave like an unbounded wildcard match.
      expect(Room.search_name(%q("mlb OR *))).to be_empty
    end

    it "keeps the index untouched when the surrounding transaction rolls back" do
      ActiveRecord::Base.transaction(requires_new: true) do
        create(:room, facility_code: "MLB9797")
        raise ActiveRecord::Rollback
      end
      expect(Room.search_name("mlb9797")).to be_empty
    end

    it "does not bleed into Building's search index" do
      create(:room, facility_code: "MLB1200")
      expect(Building.search_name("mlb")).to be_empty
    end

    it "rebuilds the index from scratch via .rebuild_search_index!" do
      room = create(:room, facility_code: "MLB1200")
      Room.connection.execute("DELETE FROM room_search_index")
      expect(Room.search_name("mlb")).to be_empty
      Room.rebuild_search_index!
      expect(Room.search_name("mlb")).to contain_exactly(room)
    end
  end

  describe "attachments" do
    it "allows PDF for the seating chart but not the panorama; caps size at 10MB" do
      room = build(:room)
      room.panorama.attach(io: StringIO.new("%PDF-"), filename: "a.pdf", content_type: "application/pdf")
      expect(room).not_to be_valid
      room = build(:room)
      room.seating_chart.attach(io: StringIO.new("%PDF-"), filename: "c.pdf", content_type: "application/pdf")
      expect(room).to be_valid
    end

    it "accepts a HEIC panorama, since a phone is the likely source" do
      room = build(:room)
      room.panorama.attach(io: heic_io, filename: "pano.heic", content_type: "image/heic")

      # Assert the sniffed type, not the declared one: Marcel overrides the
      # caller's declaration, so without this the example would pass on a PNG.
      expect(room.panorama.blob.content_type).to eq("image/heic")
      expect(room).to be_valid
    end

    it "accepts a HEIF seating chart" do
      room = build(:room)
      room.seating_chart.attach(io: heif_io, filename: "chart.heif", content_type: "image/heif")

      expect(room.seating_chart.blob.content_type).to eq("image/heif")
      expect(room).to be_valid
    end
  end

  describe "flat panorama lifecycle" do
    include ActiveJob::TestHelper   # NOT globally included in this suite

    def room_with_flat_panorama
      workspace = create(:workspace, slug: "flat-purge-ws", personal: false)
      room = nil
      perform_enqueued_jobs do
        room = create(:room, :with_equirect_panorama,
                      building: create(:building, workspace: workspace), workspace: workspace)
      end
      room
    end

    it "purges the flat render when the panorama is removed" do
      room = room_with_flat_panorama
      expect(room.reload.flat_panorama).to be_attached

      perform_enqueued_jobs { room.update!(remove_panorama: "1") }

      room.reload
      expect(room.panorama).not_to be_attached
      expect(room.flat_panorama).not_to be_attached
    end

    it "leaves the render alone when the checkbox is unchecked" do
      room = room_with_flat_panorama
      perform_enqueued_jobs { room.update!(remove_panorama: "0") }

      expect(room.reload.flat_panorama).to be_attached
    end

    # The cascade is scoped to the PANORAMA slot: removing a different
    # attachment must not take the flat render down with it.
    it "purges the seating chart but leaves the flat panorama render alone" do
      room = room_with_flat_panorama
      room.seating_chart.attach(io: Rails.root.join("spec/fixtures/files/room.jpg").open,
                                filename: "room.jpg", content_type: "image/jpeg")
      room.save!

      perform_enqueued_jobs { room.update!(remove_seating_chart: "1") }

      room.reload
      expect(room.seating_chart).not_to be_attached
      expect(room.flat_panorama).to be_attached
    end

    it "replaces the render when the panorama is replaced" do
      room = room_with_flat_panorama
      original = room.reload.flat_panorama.blob.id

      perform_enqueued_jobs do
        room.panorama.attach(io: Rails.root.join("spec/fixtures/files/equirect.png").open,
                             filename: "replacement.png", content_type: "image/png")
      end

      expect(room.reload.flat_panorama.blob.id).not_to eq(original)
      expect(room.flat_panorama.blob.metadata["source_blob_key"]).to eq(room.panorama.blob.key)
    end

    # The `after_destroy_commit :purge_flat_panorama` half of
    # config/initializers/flat_panorama_callbacks.rb had ZERO coverage: the
    # example above passes with that hook deleted, because the replacement's
    # own render overwrites the attachment regardless. The hook only matters
    # when the replacement render FAILS — replace a good equirect with the
    # non-2:1 room.jpg and, without the destroy hook, the room keeps serving a
    # rectilinear view of a photo that is no longer attached to it, with
    # data-panorama-preview-source cheerfully reporting "flat_render".
    it "purges the stale render when the replacement panorama cannot be rendered" do
      room = room_with_flat_panorama
      expect(room.reload.flat_panorama).to be_attached

      perform_enqueued_jobs do
        room.panorama.attach(io: Rails.root.join("spec/fixtures/files/room.jpg").open,
                             filename: "not_equirect.jpg", content_type: "image/jpeg")
      end

      room.reload
      expect(room.panorama).to be_attached
      expect(room.flat_panorama).not_to be_attached
      expect(room.flat_render_failed?).to be(true)
    end

    describe "#flat_render_current?" do
      it "is false when the stamped blob's file is gone" do
        room = room_with_flat_panorama
        expect(room.reload.flat_render_current?).to be(true)

        blob = room.flat_panorama.blob
        blob.service.delete(blob.key)

        expect(room.flat_render_current?).to be(false)
      end

      it "is false when the render was made under a different projection recipe" do
        room = room_with_flat_panorama
        expect(room.reload.flat_render_current?).to be(true)

        allow(Panorama::Rectilinear).to receive(:signature).and_return("hfov90-aspect2-w1024")

        expect(room.flat_render_current?).to be(false)
      end
    end
  end
end
