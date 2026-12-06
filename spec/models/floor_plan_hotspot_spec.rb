require "rails_helper"

RSpec.describe FloorPlanHotspot, type: :model do
  it_behaves_like "a tenanted directory record", :floor_plan_hotspot

  it "has a valid factory" do
    expect(build(:floor_plan_hotspot)).to be_valid
  end

  describe "points" do
    it "is required" do
      expect(build(:floor_plan_hotspot, points: nil)).not_to be_valid
    end

    it "needs at least three corners" do
      hotspot = build(:floor_plan_hotspot, points: [ [ 1, 1 ], [ 5, 5 ] ])

      expect(hotspot).not_to be_valid
      expect(hotspot.errors[:points]).not_to be_empty
    end

    it "allows at most 64 corners" do
      many = Array.new(65) { |i| [ i % 2 * 10.0, i * 1.0 ] }

      expect(build(:floor_plan_hotspot, points: many)).not_to be_valid
    end

    it "rejects a corner outside the image" do
      expect(build(:floor_plan_hotspot, points: [ [ 0, 0 ], [ 101, 0 ], [ 50, 50 ] ])).not_to be_valid
      expect(build(:floor_plan_hotspot, points: [ [ 0, 0 ], [ -1, 0 ], [ 50, 50 ] ])).not_to be_valid
    end

    it "rejects a corner that is not a pair of numbers" do
      expect(build(:floor_plan_hotspot, points: [ [ 0, 0 ], [ "a", 0 ], [ 50, 50 ] ])).not_to be_valid
      expect(build(:floor_plan_hotspot, points: [ [ 0, 0 ], [ 5 ], [ 50, 50 ] ])).not_to be_valid
    end

    it "rejects a shape with no area" do
      expect(build(:floor_plan_hotspot, points: [ [ 0, 0 ], [ 10, 10 ], [ 20, 20 ] ])).not_to be_valid
    end
  end

  describe "room" do
    it "is limited to one hotspot per room" do
      first = create(:floor_plan_hotspot)
      duplicate = build(:floor_plan_hotspot, floor: first.floor, room: first.room)

      expect(duplicate).not_to be_valid
    end

    it "must belong to the hotspot's floor" do
      hotspot = build(:floor_plan_hotspot)
      hotspot.room = create(:room, building: hotspot.floor.building, workspace: hotspot.workspace, floor: create(:floor, building: hotspot.floor.building))

      expect(hotspot).not_to be_valid
      expect(hotspot.errors[:room]).not_to be_empty
    end
  end

  describe ".confirmed" do
    it "excludes unconfirmed hotspots" do
      kept = create(:floor_plan_hotspot)
      create(:floor_plan_hotspot, confirmed: false)

      expect(described_class.confirmed).to contain_exactly(kept)
    end
  end

  describe "plan checksum" do
    it "records the checksum of the floor's plan when saved" do
      hotspot = build(:floor_plan_hotspot)
      hotspot.floor.plan.attach(io: file_fixture("room.jpg").open, filename: "p.jpg", content_type: "image/jpeg")

      hotspot.save!

      expect(hotspot.plan_checksum).to eq(hotspot.floor.plan.blob.checksum)
    end

    it "records nothing when the floor has no plan" do
      expect(create(:floor_plan_hotspot).plan_checksum).to be_nil
    end
  end

  describe "#stale?" do
    it "is false right after the shape is saved" do
      hotspot = build(:floor_plan_hotspot)
      hotspot.floor.plan.attach(io: file_fixture("room.jpg").open, filename: "p.jpg", content_type: "image/jpeg")
      hotspot.save!

      expect(hotspot).not_to be_stale
    end

    it "is true once the floor's plan is replaced by a different image" do
      hotspot = build(:floor_plan_hotspot)
      hotspot.floor.plan.attach(io: file_fixture("room.jpg").open, filename: "p.jpg", content_type: "image/jpeg")
      hotspot.save!
      hotspot.floor.plan.attach(io: file_fixture("avatar.png").open, filename: "q.png", content_type: "image/png")

      expect(hotspot.reload).to be_stale
    end

    it "is false again after the shape is saved against the new plan" do
      hotspot = build(:floor_plan_hotspot)
      hotspot.floor.plan.attach(io: file_fixture("room.jpg").open, filename: "p.jpg", content_type: "image/jpeg")
      hotspot.save!
      hotspot.floor.plan.attach(io: file_fixture("avatar.png").open, filename: "q.png", content_type: "image/png")
      hotspot.reload.update!(confirmed: true)

      expect(hotspot).not_to be_stale
    end

    it "is false when no plan was recorded" do
      expect(create(:floor_plan_hotspot)).not_to be_stale
    end
  end

  describe "cleanup" do
    it "is removed with its room" do
      hotspot = create(:floor_plan_hotspot)

      expect { hotspot.room.destroy }.to change(described_class, :count).by(-1)
    end

    it "is removed with its floor" do
      hotspot = create(:floor_plan_hotspot)

      expect { hotspot.floor.destroy }.to change(described_class, :count).by(-1)
    end
  end
end
