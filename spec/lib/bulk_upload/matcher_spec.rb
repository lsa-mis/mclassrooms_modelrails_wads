require "rails_helper"

RSpec.describe BulkUpload::Matcher do
  # Any object responding to #filename works — the matcher only ever reads
  # `blob.filename.to_s`. A bare Struct keeps these examples free of
  # ActiveStorage attachment setup.
  UploadBlob = Struct.new(:filename)

  # Room is Tenanted (belongs_to :workspace, `for_current_workspace` scope) —
  # set the shared-workspace tenancy context the way other lib specs do
  # (spec/lib/characteristic_filter_groups_spec.rb), even though
  # Room.find_by_facility_code itself queries by the normalized column
  # directly rather than through `for_current_workspace`.
  def blob(filename) = UploadBlob.new(filename)

  it "matches a bare image filename to :gallery" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("MLB1200.jpg") ])

    expect(report.unmatched).to be_empty
    match = report.matched.first
    expect(match.blob.filename).to eq("MLB1200.jpg")
    expect(match.room).to eq(room)
    expect(match.slot).to eq(:gallery)
  end

  it "matches a lowercase filename case-insensitively and resolves the room via normalized lookup" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("mlb1200.JPG") ])

    expect(report.unmatched).to be_empty
    match = report.matched.first
    expect(match.room).to eq(room)
    expect(match.slot).to eq(:gallery)
  end

  it "matches a _pano suffix to :panorama" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("MLB1200_pano.webp") ])

    match = report.matched.first
    expect(match.room).to eq(room)
    expect(match.slot).to eq(:panorama)
  end

  it "matches a _chairs.pdf suffix to :seating_chart" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("MLB1200_chairs.pdf") ])

    match = report.matched.first
    expect(match.room).to eq(room)
    expect(match.slot).to eq(:seating_chart)
  end

  it "matches a _chairs.png suffix to :seating_chart" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("MLB1200_chairs.png") ])

    match = report.matched.first
    expect(match.room).to eq(room)
    expect(match.slot).to eq(:seating_chart)
  end

  it "reports an unrecognized extension as :unrecognized_filename" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("notes.txt") ])

    expect(report.matched).to be_empty
    unmatched = report.unmatched.first
    expect(unmatched.blob.filename).to eq("notes.txt")
    expect(unmatched.reason).to eq(:unrecognized_filename)
  end

  it "reports a recognized filename with no matching room as :room_not_found" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("ZZZ9999.jpg") ])

    expect(report.matched).to be_empty
    unmatched = report.unmatched.first
    expect(unmatched.blob.filename).to eq("ZZZ9999.jpg")
    expect(unmatched.reason).to eq(:room_not_found)
  end

  it "lets the _pano suffix win over the bare-image pattern (pattern precedence)" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([ blob("MLB1200_pano.jpg") ])

    match = report.matched.first
    expect(match.slot).to eq(:panorama)
    expect(match.slot).not_to eq(:gallery)
  end

  it "sorts a mixed batch into matched and unmatched buckets" do
    workspace = create(:workspace)
    building = create(:building, workspace: workspace)
    room = create(:room, workspace: workspace, building: building, facility_code: "MLB1200")
      Current.workspace = workspace
    report = described_class.call([
      blob("MLB1200.jpg"),
      blob("MLB1200_pano.webp"),
      blob("notes.txt"),
      blob("ZZZ9999.jpg")
    ])

    expect(report.matched.map(&:slot)).to contain_exactly(:gallery, :panorama)
    expect(report.unmatched.map(&:reason)).to contain_exactly(:unrecognized_filename, :room_not_found)
  end
end
