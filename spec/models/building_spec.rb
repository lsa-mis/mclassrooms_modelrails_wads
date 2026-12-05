require "rails_helper"

RSpec.describe Building, type: :model do
  it_behaves_like "a tenanted directory record", :building

  describe "validations" do
    it "requires bldrecnbr" do
      building = build(:building, bldrecnbr: nil)
      expect(building).not_to be_valid
    end

    it "requires name" do
      building = build(:building, name: nil)
      expect(building).not_to be_valid
    end

    it "enforces bldrecnbr uniqueness" do
      create(:building, bldrecnbr: "1000001")
      duplicate = build(:building, bldrecnbr: "1000001")

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:bldrecnbr]).not_to be_empty
    end

    it "enforces bldrecnbr uniqueness globally, even across workspaces" do
      # Deliberate divergence from Campus/Unit: bldrecnbr is a U-M-wide
      # natural key, so uniqueness is NOT workspace-scoped.
      workspace = create(:workspace)
      create(:building, workspace: workspace, bldrecnbr: "1000002")
      duplicate = build(:building, workspace: create(:workspace), bldrecnbr: "1000002")

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:bldrecnbr]).not_to be_empty
    end
  end

  describe "#to_param" do
    it "routes by the stable bldrecnbr natural key, not the serial id" do
      # bldrecnbr is the U-M-wide, unique, non-null natural key, so building
      # URLs (/buildings/:id) are stable and meaningful rather than exposing an
      # internal auto-increment. BuildingsController#set_building finds by
      # bldrecnbr to match.
      building = build(:building, bldrecnbr: "1000042")
      expect(building.to_param).to eq("1000042")
    end
  end

  describe "visibility scopes (D6: sync-owned in_feed vs. curation-owned hidden_at)" do
    describe ".listed" do
      it "includes only records that are in_feed AND not hidden" do
        listed_building = create(:building, in_feed: true, hidden_at: nil)
        in_feed_but_hidden = create(:building, in_feed: true, hidden_at: Time.current)
        not_in_feed_and_visible = create(:building, in_feed: false, hidden_at: nil)
        not_in_feed_and_hidden = create(:building, in_feed: false, hidden_at: Time.current)
        expect(Building.listed).to contain_exactly(listed_building)
      end
    end

    describe ".hidden" do
      it "includes every record with a hidden_at, regardless of in_feed" do
        listed_building = create(:building, in_feed: true, hidden_at: nil)
        in_feed_but_hidden = create(:building, in_feed: true, hidden_at: Time.current)
        not_in_feed_and_visible = create(:building, in_feed: false, hidden_at: nil)
        not_in_feed_and_hidden = create(:building, in_feed: false, hidden_at: Time.current)
        expect(Building.hidden).to contain_exactly(in_feed_but_hidden, not_in_feed_and_hidden)
      end
    end

    describe ".not_in_feed" do
      it "includes every record with in_feed false, regardless of hidden_at" do
        listed_building = create(:building, in_feed: true, hidden_at: nil)
        in_feed_but_hidden = create(:building, in_feed: true, hidden_at: Time.current)
        not_in_feed_and_visible = create(:building, in_feed: false, hidden_at: nil)
        not_in_feed_and_hidden = create(:building, in_feed: false, hidden_at: Time.current)
        expect(Building.not_in_feed).to contain_exactly(not_in_feed_and_visible, not_in_feed_and_hidden)
      end
    end
  end

  describe ".with_classrooms" do
    it "includes only buildings with at least one classroom" do
      classroom_building = create(:building)
      create(:room, building: classroom_building)
      office_building = create(:building)
      create(:room, building: office_building, room_type: "Office")

      expect(Building.with_classrooms).to contain_exactly(classroom_building)
    end
  end

  describe ".search_name (D3 — FTS5)" do
    it "matches on name, nickname, and abbreviation prefixes, case-insensitively" do
      building = create(:building, name: "Mason Hall", nickname: "Mason", abbreviation: "MH")
      expect(Building.search_name("maso")).to contain_exactly(building)
      expect(Building.search_name("MH")).to contain_exactly(building)
    end

    it "re-indexes on update: a rename stops matching the old term" do
      building = create(:building, name: "Old Name")
      expect(Building.search_name("old")).to contain_exactly(building)
      building.update!(name: "New Name")
      expect(Building.search_name("old")).to be_empty
      expect(Building.search_name("new")).to contain_exactly(building)
    end

    it "drops a building from the index when it is destroyed" do
      building = create(:building, name: "Mason Hall")
      expect { building.destroy! }.to change(Building, :count).by(-1)
      expect(Building.search_name("mason")).to be_empty
    end

    it "cascades destroy to its notes when a real note is attached" do
      building = create(:building, name: "Mason Hall")
      create(:note, notable: building, workspace: building.workspace)

      aggregate_failures do
        expect { building.destroy! }
          .to change(Building, :count).by(-1)
          .and change(Note, :count).by(-1)
      end
    end

    it "returns Building.none for a blank query" do
      create(:building, name: "Mason Hall")
      expect(Building.search_name("")).to be_empty
      expect(Building.search_name(nil)).to be_empty
      expect(Building.search_name("   ")).to be_empty
    end

    it "does not raise or inject FTS5 syntax on hostile input" do
      create(:building, name: "Mason Hall")
      expect { Building.search_name(%q("mason OR *)) }.not_to raise_error
      expect { Building.search_name("mason*") }.not_to raise_error
      expect { Building.search_name("mason-hall") }.not_to raise_error
      expect { Building.search_name("café") }.not_to raise_error
      expect { Building.search_name(%q(" UNION SELECT * FROM users--)) }.not_to raise_error
      # Tokens are reduced to bare [[:alnum:]] runs before being re-quoted, so
      # stray quotes/asterisks/SQL keywords never reach FTS5 as live syntax —
      # "OR"/"*" here are inert literal search terms, not boolean operators,
      # so this does NOT behave like an unbounded wildcard match.
      expect(Building.search_name(%q("mason OR *))).to be_empty
    end

    it "keeps the index untouched when the surrounding transaction rolls back" do
      ActiveRecord::Base.transaction(requires_new: true) do
        create(:building, name: "Rollback Hall")
        raise ActiveRecord::Rollback
      end
      expect(Building.search_name("rollback")).to be_empty
    end

    it "does not bleed into Room's search index" do
      create(:building, name: "Mason Hall")
      expect(Room.search_name("mason")).to be_empty
    end

    it "rebuilds the index from scratch via .rebuild_search_index!" do
      building = create(:building, name: "Mason Hall")
      Building.connection.execute("DELETE FROM building_search_index")
      expect(Building.search_name("mason")).to be_empty
      Building.rebuild_search_index!
      expect(Building.search_name("mason")).to contain_exactly(building)
    end
  end

  describe "#hidden?" do
    it "is true when hidden_at is present" do
      building = build(:building, hidden_at: Time.current)
      expect(building).to be_hidden
    end

    it "is false when hidden_at is nil" do
      building = build(:building, hidden_at: nil)
      expect(building).not_to be_hidden
    end
  end

  describe "#display_name" do
    it "returns just the name when there is no nickname" do
      building = build(:building, name: "Chemistry Building", nickname: nil)
      expect(building.display_name).to eq("Chemistry Building")
    end

    it "appends the nickname in parens when present" do
      building = build(:building, name: "Chemistry Building", nickname: "Chem")
      expect(building.display_name).to eq("Chemistry Building (Chem)")
    end
  end

  describe "#full_address" do
    it "joins the present address components with commas" do
      building = build(:building, address: "812 E Washington St", city: "Ann Arbor", state: "MI",
        zip: "48109", country: "USA")
      expect(building.full_address).to eq("812 E Washington St, Ann Arbor, MI 48109, USA")
    end

    it "omits blank components instead of leaving stray commas" do
      building = build(:building, address: "812 E Washington St", city: "Ann Arbor", state: nil, zip: nil, country: nil)
      expect(building.full_address).to eq("812 E Washington St, Ann Arbor")
    end
  end

  describe "photo attachment validations" do
    it "accepts a small PNG" do
      building = build(:building)
      building.photo.attach(
        io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")),
        filename: "photo.png",
        content_type: "image/png"
      )
      expect(building).to be_valid
    end

    it "accepts a HEIC photo, since a phone is the likely source" do
      building = build(:building)
      building.photo.attach(io: heic_io, filename: "photo.heic", content_type: "image/heic")

      expect(building.photo.blob.content_type).to eq("image/heic")
      expect(building).to be_valid
    end

    it "rejects a PDF" do
      building = build(:building)
      building.photo.attach(
        io: StringIO.new("fake pdf content"),
        filename: "photo.pdf",
        content_type: "application/pdf"
      )
      expect(building).not_to be_valid
      expect(building.errors[:photo]).not_to be_empty
    end

    it "rejects an oversized (11MB) PNG" do
      building = build(:building)
      building.photo.attach(
        io: StringIO.new("x" * 11.megabytes),
        filename: "photo.png",
        content_type: "image/png"
      )
      expect(building).not_to be_valid
      expect(building.errors[:photo]).not_to be_empty
    end
  end
end
