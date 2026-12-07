require "rails_helper"

RSpec.describe FloorPlanOcr do
  def proposals(room_numbers: %w[1511 1512 1405 1423])
    described_class.proposals(tsv: file_fixture("floor_plan_ocr.tsv").read, image_width: 1000, image_height: 2000, room_numbers: room_numbers)
  end

  def for_room(number) = proposals.find { |p| p[:room_number] == number }

  it "proposes a rectangle centered on the printed number and twice its size, in percent" do
    expect(for_room("1511")[:points]).to eq([ [ 72.0, 20.5 ], [ 88.0, 20.5 ], [ 88.0, 24.5 ], [ 72.0, 24.5 ] ])
  end

  it "ignores text that is not one of the floor's room numbers" do
    expect(proposals.map { |p| p[:room_number] }).not_to include("CLASSROOM")
  end

  it "ignores low-confidence readings" do
    expect(for_room("1512")).to be_nil
  end

  it "keeps only the highest-confidence reading of a number seen twice" do
    expect(proposals.count { |p| p[:room_number] == "1405" }).to eq(1)
    expect(for_room("1405")[:points].first).to eq([ 27.0, 49.5 ])
  end

  it "clamps corners to the image" do
    corners = for_room("1423")[:points].flatten

    expect(corners.max).to eq(100.0)
    expect(corners.min).to be >= 0.0
  end

  it "proposes nothing when no numbers are given" do
    expect(proposals(room_numbers: [])).to eq([])
  end

  describe ".propose_for" do
    def scene
      floor = create(:floor, label: "1")
      floor.plan.attach(io: file_fixture("room.jpg").open, filename: "p.jpg", content_type: "image/jpeg")
      floor.plan.analyze
      room = create(:room, building: floor.building, workspace: floor.workspace, floor: floor, room_number: "1511")
      [ floor, room ]
    end

    def reader_for(floor, text)
      width, height = floor.plan.metadata.values_at("width", "height")
      row = [ 5, 1, 1, 1, 1, 1, 0, 0, width / 10, height / 10, 90, text ].join("\t")
      ->(_path) { "level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n#{row}\n" }
    end

    it "saves an unconfirmed hotspot for each classroom whose number is read off the plan" do
      floor, room = scene

      created = described_class.propose_for(floor, reader: reader_for(floor, "1511"))

      expect(created.map(&:room)).to eq([ room ])
      expect(created.first).not_to be_confirmed
      expect(created.first.points.size).to eq(4)
    end

    it "does not propose a room that already has a shape" do
      floor, room = scene
      create(:floor_plan_hotspot, floor: floor, room: room)

      expect(described_class.propose_for(floor, reader: reader_for(floor, "1511"))).to eq([])
    end

    it "ignores numbers that match no classroom on the floor" do
      floor, _room = scene

      expect(described_class.propose_for(floor, reader: reader_for(floor, "9999"))).to eq([])
    end

    it "proposes nothing for a PDF plan" do
      floor, _room = scene
      floor.plan.attach(io: file_fixture("seating_chart.pdf").open, filename: "p.pdf", content_type: "application/pdf")

      expect(described_class.propose_for(floor, reader: ->(_path) { raise "must not read a PDF" })).to eq([])
    end
  end
end
