require "open3"

module FloorPlanOcr
  MIN_CONFIDENCE = 60
  PADDING = 2.0

  def self.proposals(tsv:, image_width:, image_height:, room_numbers:)
    readings = tsv.lines.drop(1).filter_map { |line| reading(line) }
    readings.select { |r| room_numbers.include?(r[:text]) && r[:conf] >= MIN_CONFIDENCE }
            .group_by { |r| r[:text] }
            .map { |number, group| { room_number: number, points: rectangle(group.max_by { |r| r[:conf] }, image_width, image_height) } }
  end

  def self.propose_for(floor, reader: method(:tesseract_tsv))
    return [] unless floor.image_plan?

    rooms = Room.classroom.where(floor_id: floor.id).where.not(id: floor.floor_plan_hotspots.select(:room_id)).index_by(&:room_number)
    floor.plan.analyze unless floor.plan.analyzed?
    width, height = floor.plan.metadata.values_at("width", "height")
    tsv = floor.plan.blob.open { |file| reader.call(file.path) }

    proposals(tsv: tsv, image_width: width, image_height: height, room_numbers: rooms.keys).map do |proposal|
      floor.floor_plan_hotspots.create!(workspace: floor.workspace, room: rooms.fetch(proposal[:room_number]),
                                        points: proposal[:points], confirmed: false)
    end
  end

  def self.tesseract_tsv(path)
    output, status = Open3.capture2("tesseract", path, "stdout", "--psm", "11", "tsv")
    raise "tesseract failed on #{path}" unless status.success?

    output
  end

  def self.reading(line)
    fields = line.chomp.split("\t", -1)
    return if fields.size < 12

    left, top, width, height = fields[6..9].map(&:to_f)
    { left: left, top: top, width: width, height: height, conf: fields[10].to_f, text: fields[11].strip }
  end

  def self.rectangle(reading, image_width, image_height)
    center_x = reading[:left] + (reading[:width] / 2.0)
    center_y = reading[:top] + (reading[:height] / 2.0)
    half_w = reading[:width] * PADDING / 2.0
    half_h = reading[:height] * PADDING / 2.0
    left, right = [ center_x - half_w, center_x + half_w ].map { |x| percent(x, image_width) }
    top, bottom = [ center_y - half_h, center_y + half_h ].map { |y| percent(y, image_height) }
    [ [ left, top ], [ right, top ], [ right, bottom ], [ left, bottom ] ]
  end

  def self.percent(value, whole)
    (value / whole * 100).clamp(0.0, 100.0).round(1)
  end

  private_class_method :tesseract_tsv, :reading, :rectangle, :percent
end
