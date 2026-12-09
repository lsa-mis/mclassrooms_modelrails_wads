require "rails_helper"

RSpec.describe FloorPlanTrace do
  def blank_plan(width: 200, height: 100)
    Vips::Image.black(width, height).new_from_image([ 255, 255, 255 ]).copy(interpretation: :srgb)
  end

  def paint_classroom(plan, left, top, width, height)
    plan.draw_rect([ 205, 202, 229 ], left, top, width, height, fill: true)
  end

  def two_classrooms
    plan = blank_plan
    plan = paint_classroom(plan, 20, 20, 60, 50)
    paint_classroom(plan, 120, 30, 50, 40)
  end

  def corners_of(points)
    points.map { |x, y| [ x.round, y.round ] }.sort
  end

  def near_corners(*expected)
    contain_exactly(*expected.map { |x, y| match([ be_within(1.5).of(x), be_within(1.5).of(y) ]) })
  end

  describe ".assign" do
    it "pairs a region with the room whose number it reads exactly" do
      expect(described_class.assign([ [ "1200" ], [ "1201" ] ], %w[1201 1200])).to eq("1200" => 0, "1201" => 1)
    end

    it "accepts a reading that is one character off" do
      expect(described_class.assign([ [ "1409" ], [ "B310" ] ], %w[1405 B810])).to eq("1405" => 0, "B810" => 1)
    end

    it "ignores a reading more than one character off" do
      expect(described_class.assign([ [ "9999" ] ], %w[1200])).to eq({})
    end

    it "does not hand a leftover room to a region already matched exactly" do
      expect(described_class.assign([ [ "1505" ] ], %w[1505 1506])).to eq("1505" => 0)
    end

    it "skips a region that is equally close to two rooms" do
      expect(described_class.assign([ [ "1203" ] ], %w[1202 1204])).to eq({})
    end

    it "skips a room that two regions both read exactly" do
      expect(described_class.assign([ [ "1200" ], [ "1200" ] ], %w[1200])).to eq({})
    end

    it "drops a region that reads another room's number when it competes for a room" do
      expect(described_class.assign([ [ "2440" ], [ "21440" ] ], %w[2140], %w[2440])).to eq("2140" => 1)
    end

    it "keeps a lone one-off match even when the reading is another room's number" do
      expect(described_class.assign([ [ "3000" ] ], %w[3600], %w[3000])).to eq("3600" => 0)
    end

    it "still pairs a region that reads the wanted room exactly beside another room's number" do
      expect(described_class.assign([ [ "2440", "2140" ] ], %w[2140], %w[2440])).to eq("2140" => 0)
    end

    it "uses any word read in the region" do
      expect(described_class.assign([ [ "XXXX", "1200" ] ], %w[1200])).to eq("1200" => 0)
    end
  end

  describe ".read_region" do
    def region(turned: []) = Data.define(:crop, :ink, :solid, :hull, :turned).new(crop: :plain, ink: :text_only, solid: :solid, hull: -> { :hull }, turned: turned)

    it "keeps the plain reading when it already names a room" do
      calls = []
      reader = ->(crop, _mode) { calls << crop; [ "1200" ] }

      expect(described_class.read_region(region, %w[1200], reader)).to eq([ "1200" ])
      expect(calls).to eq([ :plain ])
    end

    it "reads the text-only crop as well when the plain reading names no room" do
      reader = ->(crop, _mode) { crop == :plain ? [ "XXXX" ] : [ "1800" ] }

      expect(described_class.read_region(region, %w[1800], reader)).to eq(%w[XXXX 1800])
    end

    it "reads the text-only crop when the plain reading found nothing" do
      reader = ->(crop, _mode) { crop == :plain ? [] : [ "1800" ] }

      expect(described_class.read_region(region, %w[1800], reader)).to eq([ "1800" ])
    end

    it "reads the outlined text filled in when the other crops name no room" do
      reader = ->(crop, _mode) { crop == :solid ? [ "2600" ] : [ "XXXX" ] }

      expect(described_class.read_region(region, %w[2600], reader)).to eq(%w[XXXX XXXX 2600])
    end

    it "reads the room's convex hull when its number sits at the edge of the shape" do
      reader = ->(crop, _mode) { crop == :hull ? [ "2050" ] : [ "XXXX" ] }

      expect(described_class.read_region(region, %w[2050], reader)).to eq(%w[XXXX XXXX XXXX 2050])
    end

    it "reads the turned views after the upright ones, with the page mode each carries" do
      calls = []
      reader = ->(crop, mode) { calls << [ crop, mode ]; [ "XXXX" ] }
      described_class.read_region(region(turned: [ [ :left, 6 ], [ :left, 4 ], [ :right, 6 ] ]), %w[2070], reader)

      expect(calls.last(3)).to eq([ [ :left, 6 ], [ :left, 4 ], [ :right, 6 ] ])
    end

    it "accepts a sideways reading that names a room" do
      reader = ->(crop, mode) { crop == :left && mode == 4 ? [ "2066" ] : [ "XXXX" ] }

      expect(described_class.read_region(region(turned: [ [ :left, 6 ], [ :left, 4 ] ]), %w[2060], reader).last).to eq("2066")
    end

    it "stops reading as soon as a view names a room" do
      calls = []
      reader = ->(crop, _mode) { calls << crop; crop == :solid ? [ "2070" ] : [ "XXXX" ] }
      described_class.read_region(region(turned: [ [ :left, 6 ] ]), %w[2070], reader)

      expect(calls).to eq(%i[plain text_only solid])
    end
  end

  describe ".simplify" do
    it "reduces a pixel-by-pixel outline of a rectangle to its four corners" do
      outline = (0..10).map { |x| [ x, 0 ] } + (1..8).map { |y| [ 10, y ] } +
                (0..10).to_a.reverse.map { |x| [ x, 8 ] } + (1..7).to_a.reverse.map { |y| [ 0, y ] }

      expect(corners_of(described_class.simplify(outline, 1.0))).to eq([ [ 0, 0 ], [ 0, 8 ], [ 10, 0 ], [ 10, 8 ] ])
    end

    it "keeps a real notch that is larger than the tolerance" do
      outline = [ [ 0, 0 ], [ 10, 0 ], [ 10, 4 ], [ 6, 4 ], [ 6, 8 ], [ 0, 8 ] ]

      expect(described_class.simplify(outline, 0.5).size).to eq(6)
    end
  end

  describe ".regions" do
    it "finds each lavender room as a shape in percent of the image" do
      regions = described_class.regions(two_classrooms)

      expect(regions.size).to eq(2)
      expect(regions.map(&:points)).to contain_exactly(
        near_corners([ 10, 20 ], [ 10, 70 ], [ 40, 20 ], [ 40, 70 ]),
        near_corners([ 60, 30 ], [ 60, 70 ], [ 85, 30 ], [ 85, 70 ])
      )
    end

    it "keeps two rooms that share a wall apart" do
      plan = paint_classroom(blank_plan, 20, 20, 60, 50)
      plan = plan.draw_rect([ 0, 0, 0 ], 49, 20, 2, 50, fill: true)

      expect(described_class.regions(plan).size).to eq(2)
    end

    it "ignores a speck too small to be a room" do
      plan = paint_classroom(two_classrooms, 5, 5, 3, 3)

      expect(described_class.regions(plan).size).to eq(2)
    end

    it "finds rooms filled with the plan's most common colour when there is no lavender" do
      plan = blank_plan.draw_rect([ 14, 177, 168 ], 20, 20, 60, 50, fill: true).draw_rect([ 14, 177, 168 ], 120, 30, 50, 40, fill: true)
      plan = plan.draw_rect([ 250, 200, 10 ], 90, 80, 15, 15, fill: true)

      expect(described_class.regions(plan).size).to eq(2)
    end

    it "finds rooms in a bluer shade of lavender on the same plan" do
      plan = blank_plan(width: 400)
      [ 10, 80, 150 ].each { |left| plan = paint_classroom(plan, left, 10, 60, 50) }
      plan = plan.draw_rect([ 204, 204, 255 ], 230, 10, 30, 40, fill: true)

      expect(described_class.regions(plan).size).to eq(4)
    end

    it "prefers lavender over another colour on the same plan" do
      plan = blank_plan.draw_rect([ 14, 177, 168 ], 20, 20, 100, 70, fill: true)
      plan = paint_classroom(plan, 130, 30, 40, 40)

      expect(described_class.regions(plan).sole.points).to near_corners([ 65, 30 ], [ 65, 70 ], [ 85, 30 ], [ 85, 70 ])
    end

    it "reads white text outlined in a dark colour as solid glyphs" do
      plan = blank_plan(width: 400, height: 200).draw_rect([ 14, 177, 168 ], 20, 20, 360, 160, fill: true)
      plan = plan.draw_rect([ 255, 255, 255 ], 150, 80, 80, 40, fill: true).draw_rect([ 0, 90, 90 ], 150, 80, 80, 40)

      expect(described_class.regions(plan).sole.solid.getpoint(540, 270).first).to be < 255
    end

    it "finds nothing on a plan with no lavender" do
      expect(described_class.regions(blank_plan)).to eq([])
    end

    it "outlines a room around the text printed inside it" do
      plan = paint_classroom(blank_plan, 20, 20, 100, 60).draw_rect([ 0, 0, 0 ], 60, 40, 20, 20, fill: true)

      expect(described_class.regions(plan).sole.points).to near_corners([ 10, 20 ], [ 10, 80 ], [ 60, 20 ], [ 60, 80 ])
    end

    it "keeps the printed text in the crop it reads the number from" do
      plan = paint_classroom(blank_plan, 20, 20, 100, 60).draw_rect([ 0, 0, 0 ], 60, 40, 20, 20, fill: true)

      expect(described_class.regions(plan).sole.crop.min).to be < 50
    end

    it "whites out everything in the crop that is not text" do
      expect(described_class.regions(two_classrooms).map { |region| region.crop.min }).to all(eq(255))
    end

    it "leaves out a neighbouring room's text from the crop" do
      plan = paint_classroom(blank_plan, 20, 20, 60, 50).draw_rect([ 0, 0, 0 ], 90, 40, 10, 10, fill: true)

      expect(described_class.regions(plan).sole.crop.min).to eq(255)
    end

    it "joins a tiered room cut by thin seating lines on a large plan" do
      plan = paint_classroom(blank_plan(width: 2000, height: 400), 100, 50, 600, 300)
      [ 120, 160, 200, 240 ].each { |y| plan = plan.draw_rect([ 20, 20, 90 ], 100, y, 600, 2, fill: true) }

      expect(described_class.regions(plan).size).to eq(1)
    end

    it "turns the text of every region both ways, in both page modes for a tall one" do
      tall = paint_classroom(blank_plan(width: 400, height: 400), 20, 20, 60, 200)
      wide = paint_classroom(blank_plan(width: 400, height: 400), 20, 20, 200, 60)

      expect([ described_class.regions(tall).sole.turned.size, described_class.regions(wide).sole.turned.size ]).to eq([ 8, 4 ])
    end

    it "gives each region a second crop with only the heavy text left" do
      plan = paint_classroom(blank_plan(width: 2000, height: 400), 100, 50, 600, 300)
      plan = plan.draw_rect([ 20, 20, 90 ], 100, 120, 600, 2, fill: true).draw_rect([ 0, 0, 0 ], 300, 180, 40, 40, fill: true)
      ink = described_class.regions(plan).sole.ink

      expect([ ink.min, ink.max ]).to eq([ 0, 255 ])
    end

    it "finds the eight classrooms on a real plan" do
      plan = Vips::Image.new_from_file(file_fixture("floor_plan_east_quad_1.jpg").to_s)

      expect(described_class.regions(plan).size).to eq(8)
    end
  end

  describe ".propose_for" do
    def floor_with_plan(plan)
      floor = create(:floor, label: "2")
      floor.plan.attach(io: StringIO.new(plan.write_to_buffer(".png")), filename: "plan.png", content_type: "image/png")
      floor
    end

    def reader_returning(*readings)
      queue = readings.dup
      ->(_crop, _mode = 6) { queue.shift || [] }
    end

    it "saves each matched room as an unconfirmed shape that follows its outline" do
      floor = floor_with_plan(two_classrooms)
      first = create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")
      second = create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1201")

      created = described_class.propose_for(floor, reader: reader_returning([ "1200" ], [ "1201" ]))

      expect(created.map(&:room)).to contain_exactly(first, second)
      expect(created).to all(have_attributes(confirmed: false))
      expect(floor.floor_plan_hotspots.find_by!(room: first).points).to near_corners([ 10, 20 ], [ 10, 70 ], [ 40, 20 ], [ 40, 70 ])
    end

    it "tolerates a reading that is one character off" do
      floor = floor_with_plan(two_classrooms)
      room = create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")

      created = described_class.propose_for(floor, reader: reader_returning([ "1209" ], []))

      expect(created.map(&:room)).to eq([ room ])
    end

    it "leaves a room that already has a shape alone" do
      floor = floor_with_plan(two_classrooms)
      room = create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")
      create(:floor_plan_hotspot, floor: floor, room: room)

      expect(described_class.propose_for(floor, reader: reader_returning([ "1200" ], []))).to eq([])
    end

    it "raises Unavailable when tesseract is not installed" do
      floor = floor_with_plan(two_classrooms)
      create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")
      allow(Open3).to receive(:capture2).and_raise(Errno::ENOENT)

      expect { described_class.propose_for(floor) }.to raise_error(FloorPlanTrace::Unavailable)
    end

    it "raises Unavailable when tesseract fails" do
      floor = floor_with_plan(two_classrooms)
      create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")
      allow(Open3).to receive(:capture2).and_return([ "", instance_double(Process::Status, success?: false) ])

      expect { described_class.propose_for(floor) }.to raise_error(FloorPlanTrace::Unavailable)
    end

    it "does not run tesseract on a plan with no lavender" do
      floor = floor_with_plan(blank_plan)
      create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")
      allow(Open3).to receive(:capture2)

      expect(described_class.propose_for(floor)).to eq([])
      expect(Open3).not_to have_received(:capture2)
    end

    it "proposes nothing for a PDF plan" do
      floor = create(:floor)
      floor.plan.attach(io: file_fixture("seating_chart.pdf").open, filename: "plan.pdf", content_type: "application/pdf")

      expect(described_class.propose_for(floor, reader: reader_returning)).to eq([])
    end

    it "proposes nothing for a floor without a plan" do
      expect(described_class.propose_for(create(:floor), reader: reader_returning)).to eq([])
    end
  end
end
