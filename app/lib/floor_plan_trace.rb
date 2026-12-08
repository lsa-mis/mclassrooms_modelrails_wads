require "open3"
require "tempfile"

module FloorPlanTrace
  Region = Data.define(:points, :crop, :ink, :solid, :hull, :turned)

  class Unavailable < StandardError; end

  LAVENDER_TOLERANCE = 22
  MIN_AREA = 0.0004
  SIMPLIFY = 0.012
  READ_SCALE = 3
  INK = 120
  STROKE = 3
  GAP_PER_PIXELS = 2000
  READ_MARGIN = 30
  MIN_LAVENDER_SHARE = 0.006
  FILL_SAMPLE_WIDTH = 300
  FILL_DARKEST = 90
  FILL_LIGHTEST = 240
  FILL_BIN = 32
  PAPER = 215
  OTHER_FILL_SATURATION = 80
  REACH = 17
  EXTRA_READS = 16
  TALL = 1.5
  DIRECTIONS = [ [ 1, 0 ], [ 1, 1 ], [ 0, 1 ], [ -1, 1 ], [ -1, 0 ], [ -1, -1 ], [ 0, -1 ], [ 1, -1 ] ].freeze

  def self.propose_for(floor, reader: method(:read_with_tesseract))
    return [] unless floor.image_plan?

    rooms = Room.classroom.where(floor_id: floor.id).where.not(id: floor.floor_plan_hotspots.select(:room_id)).index_by(&:room_number)
    return [] if rooms.empty?

    regions = floor.plan.blob.open { |file| regions(Vips::Image.new_from_file(file.path).autorot) }
    others = Room.where(floor_id: floor.id).pluck(:room_number) - rooms.keys
    limit = Room.classroom.where(floor_id: floor.id).count + EXTRA_READS
    assigned = assign(read_regions(regions, rooms.keys, reader, limit), rooms.keys, others)

    assigned.map do |number, index|
      floor.floor_plan_hotspots.create!(workspace: floor.workspace, room: rooms.fetch(number),
                                        points: regions.fetch(index).points, confirmed: false)
    end
  end

  def self.read_regions(regions, numbers, reader, limit)
    reads = Array.new(regions.size)
    unmatched = numbers
    regions.each_index.sort_by { |index| -regions[index].crop.width * regions[index].crop.height }.each_with_index do |index, rank|
      reads[index] = rank < limit && unmatched.any? ? read_region(regions[index], unmatched, reader) : reader.call(regions[index].crop, 6)
      unmatched -= reads[index]
    end
    reads
  end

  def self.read_region(region, numbers, reader)
    views = [ [ region.crop, 6 ], [ region.ink, 6 ], [ region.solid, 6 ], [ region.hull.call, 6 ], *region.turned ]
    views.each_with_object([]) do |(view, mode), words|
      words.concat(reader.call(view, mode))
      break words if words.any? && numbers.any? { |number| distance(words, number) <= 1 }
    end
  end

  def self.assign(reads, room_numbers, others = [])
    assigned = {}
    [ 0, 1 ].each do |level|
      free = reads.each_index.reject { |index| assigned.value?(index) }
      pairs = free.product(room_numbers - assigned.keys).select { |index, number| distance(reads[index], number) == level }
      crowded = pairs.group_by(&:last).select { |_, claims| claims.size > 1 }.keys
      pairs = pairs.reject { |index, number| crowded.include?(number) && (reads[index] & others).any? }
      by_region = pairs.group_by(&:first)
      by_room = pairs.group_by(&:last)
      pairs.each { |index, number| assigned[number] = index if by_region[index].one? && by_room[number].one? }
    end
    assigned
  end

  def self.regions(image)
    image = image.flatten(background: 255) if image.has_alpha?
    image = image.colourspace(:srgb)
    lavender = lavender_in(image) || dominant_fill_in(image)
    return [] unless lavender

    labels = label_lavender(image, lavender)
    pixels = labels.write_to_memory.unpack("l*")
    first_pixel = {}
    pixels.each_with_index { |label, index| first_pixel[label] ||= index }

    first_pixel.filter_map { |label, index| region_for(image, lavender, labels, pixels, label, index) }
  end

  def self.simplify(points, tolerance)
    return points if points.size < 4

    anchor = points.first
    far = points.each_index.max_by { |index| squared_distance(points[index], anchor) }
    first_half = douglas_peucker(points[0..far], tolerance)
    second_half = douglas_peucker(points[far..] + [ anchor ], tolerance)
    first_half[0...-1] + second_half[0...-1]
  end

  def self.lavender_in(image)
    candidate = bluish(image)
    share = candidate.avg / 255.0
    return if share < MIN_LAVENDER_SHARE

    image.bandsplit.map { |band| candidate.ifthenelse(band, 0).avg / share }
  end

  def self.dominant_fill_in(image)
    small = image.resize(FILL_SAMPLE_WIDTH.to_f / image.width)
    pixels = small.write_to_memory.unpack("C*").each_slice(small.bands).map { |pixel| pixel.first(3) }
    filled = pixels.select { |pixel| (pixel.sum / 3).between?(FILL_DARKEST, FILL_LIGHTEST) }
    return if filled.empty?

    common = filled.group_by { |pixel| pixel.map { |value| value / FILL_BIN } }.values.max_by(&:size)
    common.transpose.map { |values| values.sum.to_f / values.size }
  end

  def self.bluish(image)
    red, green, blue = image.bandsplit
    (blue > red + 8) & (blue > green + 12) & (image.bandmean > 170)
  end

  def self.lavender_mask(image, lavender)
    difference = image - lavender
    near = ((difference * difference).bandmean * 3) < (LAVENDER_TOLERANCE**2)
    lavender[2] > lavender[0] + 8 && lavender[2] > lavender[1] + 12 ? near | bluish(image) : near
  end

  def self.label_lavender(image, lavender)
    kernel = Vips::Image.new_from_array([ [ 255, 255, 255 ] ] * 3)
    gap_size = 1 + (2 * (image.width / GAP_PER_PIXELS))
    gap = Vips::Image.new_from_array([ [ 255 ] * gap_size ] * gap_size)
    mask = lavender_mask(image, lavender).morph(gap, :dilate).morph(gap, :erode)
    mask = mask.morph(kernel, :erode).morph(kernel, :dilate)
    mask.labelregions(segments: true).first
  end

  def self.region_for(image, lavender, labels, pixels, label, first_index)
    width = image.width
    return unless lavender_mask(image.crop(first_index % width, first_index / width, 1, 1), lavender).avg.positive?

    outline = trace(pixels, width, image.height, label, [ first_index % width, first_index / width ])
    return if area(outline) < MIN_AREA * width * image.height

    simplified = simplify(outline, SIMPLIFY * perimeter(outline))
    return if simplified.size < 3

    crop, ink, solid, hull, turned = reading_crop(image, lavender, labels, label, outline)
    Region.new(points: simplified.map { |x, y| [ percent(x, width), percent(y, image.height) ] },
               crop: crop, ink: ink, solid: solid, hull: hull, turned: turned)
  end

  def self.trace(pixels, width, height, label, start)
    inside = ->(x, y) { x.between?(0, width - 1) && y.between?(0, height - 1) && pixels[(y * width) + x] == label }
    start_back = [ start[0] - 1, start[1] ]
    current = start
    back = start_back
    outline = []
    (pixels.size * 2).times do
      outline << current
      from = DIRECTIONS.index([ back[0] - current[0], back[1] - current[1] ])
      step = (1..8).find { |k| inside.call(current[0] + DIRECTIONS[(from + k) % 8][0], current[1] + DIRECTIONS[(from + k) % 8][1]) }
      break unless step

      back = [ current[0] + DIRECTIONS[(from + step - 1) % 8][0], current[1] + DIRECTIONS[(from + step - 1) % 8][1] ]
      current = [ current[0] + DIRECTIONS[(from + step) % 8][0], current[1] + DIRECTIONS[(from + step) % 8][1] ]
      break if current == start && back == start_back
    end
    outline
  end

  def self.reading_crop(image, lavender, labels, label, outline)
    xs, ys = outline.transpose
    left, top = xs.min, ys.min
    width, height = xs.max - left + 1, ys.max - top + 1
    own = fill_enclosed(labels.crop(left, top, width, height) == label)
    crop = own.ifthenelse(image.crop(left, top, width, height), 255)
    crop = lavender_mask(crop, lavender).ifthenelse(255, crop)
    plain, ink = [ crop, text_only(crop) ].map { |view| for_reading(view, width, height) }
    solid = solid_text(plain)
    modes = height > width * TALL ? [ 6, 4 ] : [ 6 ]
    turned = [ plain.rot90, plain.rot270, solid.rot270, solid.rot90 ].flat_map { |view| modes.map { |mode| [ view, mode ] } }
    hull = -> { glyphs_of(for_reading(hull_crop(image, lavender, outline, left, top, width, height), width, height)) }
    [ plain, ink, solid, hull, turned ]
  end

  def self.glyphs_of(view)
    red, green, blue = view.bandsplit
    paper = ((red < PAPER) | (green < PAPER) | (blue < PAPER)) == 0
    labels = paper.labelregions(segments: true).first
    outside = labels.getpoint(0, 0).first
    near = (labels == outside).morph(Vips::Image.new_from_array([ [ 255 ] * REACH ] * REACH), :dilate)
    first_layer = (labels.write_to_memory.unpack("l*").zip(near.write_to_memory.unpack("C*"))
                         .select { |label, close| close.positive? && label != outside }.map(&:first)).to_set
    pixels = labels.write_to_memory.unpack("l*").map { |label| label.zero? || first_layer.include?(label) ? 0 : 255 }
    Vips::Image.new_from_memory(pixels.pack("C*"), view.width, view.height, 1, :uchar)
  end

  def self.hull_crop(image, lavender, outline, left, top, width, height)
    mask = hull_mask(convex_hull(outline.map { |x, y| [ x - left, y - top ] }), width, height)
    crop = mask.ifthenelse(image.crop(left, top, width, height), 255)
    crop = lavender_mask(crop, lavender).ifthenelse(255, crop)
    red, green, blue = crop.bandsplit
    other_fill = ((red.maxpair(green).maxpair(blue) - red.minpair(green).minpair(blue)) > OTHER_FILL_SATURATION) & (crop.bandmean > FILL_DARKEST)
    other_fill.ifthenelse(255, crop)
  end

  def self.convex_hull(points)
    sorted = points.uniq.sort
    return sorted if sorted.size < 3

    half = lambda do |list|
      list.each_with_object([]) do |point, chain|
        chain.pop while chain.size >= 2 && cross(chain[-2], chain[-1], point) <= 0
        chain << point
      end
    end
    half.call(sorted)[0...-1] + half.call(sorted.reverse)[0...-1]
  end

  def self.cross(origin, first, second)
    ((first[0] - origin[0]) * (second[1] - origin[1])) - ((first[1] - origin[1]) * (second[0] - origin[0]))
  end

  def self.hull_mask(hull, width, height)
    Vips::Image.black(width, height).mutate do |mask|
      height.times do |row|
        xs = hull.zip(hull.rotate).filter_map { |from, to| edge_x(from, to, row + 0.5) }
        mask.draw_rect!([ 255 ], xs.min.floor, row, xs.max.ceil - xs.min.floor + 1, 1, fill: true) if xs.any?
      end
    end
  end

  def self.edge_x(from, to, row)
    return unless (from[1] <= row) != (to[1] <= row)

    from[0] + ((row - from[1]) * (to[0] - from[0]) / (to[1] - from[1]).to_f)
  end

  def self.solid_text(view)
    red, green, blue = view.bandsplit
    background = ((red < PAPER) | (green < PAPER) | (blue < PAPER)) == 0
    labels = background.labelregions(segments: true).first
    ((labels == labels.getpoint(0, 0).first) == 0).ifthenelse(0, 255)
  end

  def self.text_only(crop)
    ink = crop.bandsplit.then { |red, green, blue| (red < INK) & (green < INK) & (blue < INK) }
    stroke = Vips::Image.new_from_array([ [ 255 ] * STROKE ] * STROKE)
    ink.morph(stroke, :erode).morph(stroke, :dilate).ifthenelse(0, 255)
  end

  def self.for_reading(crop, width, height)
    crop.resize(READ_SCALE, kernel: :cubic)
        .embed(READ_MARGIN, READ_MARGIN, (width * READ_SCALE) + (2 * READ_MARGIN), (height * READ_SCALE) + (2 * READ_MARGIN), extend: :white)
  end

  def self.fill_enclosed(mask)
    width, height = mask.width, mask.height
    bytes = mask.write_to_memory.bytes
    outside = Array.new(bytes.size, false)
    pending = (0...width).flat_map { |x| [ [ x, 0 ], [ x, height - 1 ] ] } + (0...height).flat_map { |y| [ [ 0, y ], [ width - 1, y ] ] }
    until pending.empty?
      x, y = pending.pop
      next unless x.between?(0, width - 1) && y.between?(0, height - 1)

      index = (y * width) + x
      next if outside[index] || bytes[index].positive?

      outside[index] = true
      pending.push([ x + 1, y ], [ x - 1, y ], [ x, y + 1 ], [ x, y - 1 ])
    end
    Vips::Image.new_from_memory(outside.map { |out| out ? 0 : 255 }.pack("C*"), width, height, 1, :uchar)
  end

  def self.read_with_tesseract(crop, mode = 6)
    Tempfile.create([ "room", ".png" ]) do |file|
      crop.write_to_file(file.path)
      output, status = Open3.capture2("tesseract", file.path, "stdout", "--psm", mode.to_s, "-c",
                                      "tessedit_char_whitelist=ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
      raise Unavailable, "tesseract failed" unless status.success?

      output.split.map(&:upcase)
    rescue Errno::ENOENT
      raise Unavailable, "tesseract is not installed"
    end
  end

  def self.douglas_peucker(points, tolerance)
    return points if points.size < 3

    far = (1...points.size - 1).max_by { |index| line_distance(points[index], points.first, points.last) }
    return [ points.first, points.last ] if line_distance(points[far], points.first, points.last) <= tolerance

    douglas_peucker(points[0..far], tolerance)[0...-1] + douglas_peucker(points[far..], tolerance)
  end

  def self.line_distance(point, from, to)
    dx, dy = to[0] - from[0], to[1] - from[1]
    length = Math.hypot(dx, dy)
    return Math.hypot(point[0] - from[0], point[1] - from[1]) if length.zero?

    ((dy * point[0]) - (dx * point[1]) + (to[0] * from[1]) - (to[1] * from[0])).abs / length
  end

  def self.squared_distance(a, b) = ((a[0] - b[0])**2) + ((a[1] - b[1])**2)

  def self.perimeter(points)
    points.each_cons(2).sum { |a, b| Math.hypot(a[0] - b[0], a[1] - b[1]) } + Math.hypot(points.last[0] - points.first[0], points.last[1] - points.first[1])
  end

  def self.area(points)
    (points + [ points.first ]).each_cons(2).sum { |a, b| (a[0] * b[1]) - (b[0] * a[1]) }.abs / 2.0
  end

  def self.percent(value, whole) = (value.to_f / whole * 100).clamp(0.0, 100.0).round(1)

  def self.distance(words, number) = words.map { |word| DidYouMean::Levenshtein.distance(word.upcase, number.upcase) }.min

  private_class_method :lavender_in, :bluish, :lavender_mask, :label_lavender, :region_for, :trace, :reading_crop,
                       :text_only, :for_reading, :fill_enclosed, :read_with_tesseract, :douglas_peucker, :read_regions, :line_distance, :squared_distance,
                       :perimeter, :area, :percent, :distance
end
