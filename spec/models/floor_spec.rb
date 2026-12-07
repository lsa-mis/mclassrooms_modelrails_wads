require "rails_helper"

RSpec.describe Floor, type: :model do
  it_behaves_like "a tenanted directory record", :floor

  describe "validations" do
    it "requires a label" do
      floor = build(:floor, label: nil)
      expect(floor).not_to be_valid
    end

    it "is invalid with a duplicate label within the same building" do
      building = create(:building)
      create(:floor, building: building, label: "1")
      duplicate = build(:floor, building: building, label: "1")

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:label]).not_to be_empty
    end

    it "allows the same label in a different building" do
      create(:floor, label: "1")
      other = build(:floor, label: "1")

      expect(other).to be_valid
    end
  end

  describe "plan attachment validations" do
    it "accepts a PDF (allowed for floor plans)" do
      floor = build(:floor)
      floor.plan.attach(
        io: StringIO.new("fake pdf content"),
        filename: "plan.pdf",
        content_type: "application/pdf"
      )
      expect(floor).to be_valid
    end

    it "accepts a HEIF plan, since a phone is the likely source" do
      floor = build(:floor)
      floor.plan.attach(io: heif_io, filename: "plan.heif", content_type: "image/heif")

      expect(floor.plan.blob.content_type).to eq("image/heif")
      expect(floor).to be_valid
    end

    it "rejects a GIF" do
      floor = build(:floor)
      floor.plan.attach(
        io: StringIO.new("fake gif content"),
        filename: "plan.gif",
        content_type: "image/gif"
      )
      expect(floor).not_to be_valid
      expect(floor.errors[:plan]).not_to be_empty
    end
  end

  describe "#plan_side_by_side?" do
    def floor_with_plan(width:, height:)
      create(:floor).tap do |floor|
        floor.plan.attach(io: file_fixture("room.jpg").open, filename: "plan.jpg", content_type: "image/jpeg")
        floor.plan.blob.update!(metadata: floor.plan.blob.metadata.merge("width" => width, "height" => height, "analyzed" => true))
      end
    end

    it "is true for a portrait plan" do
      expect(floor_with_plan(width: 900, height: 1300).plan_side_by_side?).to be(true)
    end

    it "is true for a roughly square plan" do
      expect(floor_with_plan(width: 1000, height: 960).plan_side_by_side?).to be(true)
    end

    it "is false for a landscape plan" do
      expect(floor_with_plan(width: 1600, height: 900).plan_side_by_side?).to be(false)
    end

    it "is false when the plan has not been measured yet" do
      floor = create(:floor)
      floor.plan.attach(io: file_fixture("room.jpg").open, filename: "plan.jpg", content_type: "image/jpeg")
      floor.plan.blob.update!(metadata: floor.plan.blob.metadata.except("width", "height"))

      expect(floor.plan_side_by_side?).to be(false)
    end

    it "is false when there is no plan" do
      expect(create(:floor).plan_side_by_side?).to be(false)
    end
  end
end
