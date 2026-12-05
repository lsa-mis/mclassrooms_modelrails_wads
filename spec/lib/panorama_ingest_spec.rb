require "rails_helper"

# Bulk panorama loader: a directory of "<rmrecnbr>.jpg" files (the
# mi_locations panorama library) attached onto matching rooms' `panorama`
# slot. Idempotent: already-attached rooms are skipped unless replace:. The
# Result carries the two curation lists Dave asked for — files with no room
# in our system, and listed classrooms with no panorama.
RSpec.describe PanoramaIngest do
  include ClassroomBuilders

  around do |example|
    Dir.mktmpdir("panos") do |dir|
      @dir = dir
      example.run
    end
  end

  def add_pano(stem)
    FileUtils.cp(file_fixture("room.jpg"), File.join(@dir, "#{stem}.jpg"))
  end

  it "attaches matching files by rmrecnbr without pre-processing a variant" do
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    add_pano(covered.rmrecnbr)

    result = run_ingest(workspace)

    expect(covered.reload.panorama).to be_attached
    expect(covered.panorama.filename.to_s).to eq("#{covered.rmrecnbr}.jpg")
    # Ingest pre-processes nothing: RenderFlatPanoramaJob (enqueued by the
    # attachment callback) supplies the pane's image. This INVERTED assertion is
    # the one that fails if the old `variant(:poster).processed` line survives —
    # asserting the job was enqueued would not, because the :test adapter's
    # enqueued_jobs array is never cleared between examples in this suite.
    expect(ActiveStorage::VariantRecord.where(blob_id: covered.panorama.blob.id)).not_to exist
    expect(result.attached).to contain_exactly("#{covered.rmrecnbr}.jpg")
  end

  it "attaches a non-image file without error — content screening moved to the render job" do
    # Characterizes a real behaviour change from removing the eager
    # variant(:poster).processed call: ingest no longer reads file bytes, and
    # content_type is hardcoded (not sniffed) at attach-time, so a "not a
    # jpeg" file now attaches and validates cleanly. An undecodable panorama
    # is still caught, just later — RenderFlatPanoramaJob stamps a
    # flat_render_failed_at tombstone, visible via panoramas:flat_status.
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    File.write(File.join(@dir, "#{covered.rmrecnbr}.jpg"), "not a jpeg")

    result = run_ingest(workspace)

    expect(result.errors).to be_empty
    expect(result.attached).to contain_exactly("#{covered.rmrecnbr}.jpg")
  end

  it "reports files with no matching room and listed rooms with no panorama" do
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    add_pano(covered.rmrecnbr)
    add_pano("9999999") # no such room

    result = run_ingest(workspace)

    expect(result.unmatched_files).to contain_exactly("9999999.jpg")
    expect(result.rooms_without_panorama).to contain_exactly(bare)
  end

  it "skips already-attached rooms unless replace:, then replaces" do
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    add_pano(covered.rmrecnbr)
    run_ingest(workspace)
    original_blob = covered.reload.panorama.blob

    result = run_ingest(workspace)
    expect(result.skipped_existing).to contain_exactly("#{covered.rmrecnbr}.jpg")
    expect(covered.reload.panorama.blob).to eq(original_blob)

    result = run_ingest(workspace, replace: true)
    expect(result.replaced).to contain_exactly("#{covered.rmrecnbr}.jpg")
    expect(covered.reload.panorama.blob).not_to eq(original_blob)
  end

  it "attaches nothing on dry_run but still reports both lists as-if" do
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    add_pano(covered.rmrecnbr)
    add_pano("9999999")

    result = run_ingest(workspace, dry_run: true)

    expect(covered.reload.panorama).not_to be_attached
    expect(result.attached).to contain_exactly("#{covered.rmrecnbr}.jpg")
    expect(result.unmatched_files).to contain_exactly("9999999.jpg")
    # covered WOULD be covered — only the file-less room is reported
    expect(result.rooms_without_panorama).to contain_exactly(bare)
  end

  it "isolates per-file failures into errors and keeps going" do
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    add_pano(covered.rmrecnbr)
    add_pano(bare.rmrecnbr)
    # Force an I/O failure for one file alone. content_type is hardcoded at
    # attach-time rather than sniffed, and nothing reads the bytes eagerly
    # anymore (that was the removed variant(:poster).processed call), so
    # writing non-image bytes no longer fails anything — swap the file for a
    # directory of the same name so File.open raises for this room only.
    covered_path = File.join(@dir, "#{covered.rmrecnbr}.jpg")
    File.delete(covered_path)
    Dir.mkdir(covered_path)

    result = run_ingest(workspace)

    expect(result.errors.size).to eq(1)
    expect(result.errors.first).to include(covered.rmrecnbr)
    expect(bare.reload.panorama).to be_attached
  end

  it "never touches rooms in another workspace" do
    workspace = create(:workspace, slug: "pano-ingest-ws", personal: false)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    covered = classroom(building, "1200", 80)
    bare = classroom(building, "2330", 20)
    other_ws = create(:workspace, slug: "pano-other-ws", personal: false)
    other_building = create(:building, name: "Angell Hall", workspace: other_ws)
    foreign = classroom(other_building, "3000", 300)
    add_pano(foreign.rmrecnbr)

    result = run_ingest(workspace)

    expect(foreign.reload.panorama).not_to be_attached
    expect(result.unmatched_files).to contain_exactly("#{foreign.rmrecnbr}.jpg")
  end
end
