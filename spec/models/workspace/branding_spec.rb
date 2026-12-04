require "rails_helper"

# Workspace::Branding's examples. A concern trait is not instantiated, so its
# examples describe the model; this file is scoped by directory to the trait.
RSpec.describe Workspace, type: :model do
  describe "logo" do
    it "generates initials from name" do
      workspace = build(:workspace, name: "Acme Corp")

      expect(workspace.initials).to eq("AC")
    end

    it "limits initials to 2 characters" do
      workspace = build(:workspace, name: "The Big Company Name")

      expect(workspace.initials).to eq("TB")
    end
  end

  describe "logo attachment" do
    # HEIC/HEIF included: the iPhone camera default. Safe under Vips.block_untrusted
    # (CVE-2026-66066, see the active_storage initializer).
    %w[image/png image/jpeg image/gif image/webp image/heic image/heif].each do |content_type|
      it "accepts #{content_type}" do
        workspace = create(:workspace)
        workspace.logo.attach(io: StringIO.new("fake"), filename: "test.png", content_type: content_type)

        workspace.valid?

        expect(workspace.errors[:logo]).to be_empty
      end
    end

    it "rejects non-image content types" do
      workspace = create(:workspace)

      workspace.logo.attach(io: StringIO.new("not an image"), filename: "doc.pdf", content_type: "application/pdf")

      expect(workspace).not_to be_valid
      expect(workspace.errors[:logo]).to be_present
    end

    it "rejects files over 5MB" do
      workspace = create(:workspace)

      workspace.logo.attach(io: StringIO.new("x" * 6.megabytes), filename: "big.png", content_type: "image/png")

      expect(workspace).not_to be_valid
      expect(workspace.errors[:logo]).to be_present
    end
  end

  describe "logo_original attachment" do
    it "rejects non-image content types" do
      workspace = create(:workspace)

      workspace.logo_original.attach(io: StringIO.new("not an image"), filename: "doc.pdf", content_type: "application/pdf")

      expect(workspace).not_to be_valid
      expect(workspace.errors[:logo_original]).to be_present
    end

    it "rejects files over 10MB (original can be larger than cropped)" do
      workspace = create(:workspace)

      workspace.logo_original.attach(io: StringIO.new("x" * 11.megabytes), filename: "big.png", content_type: "image/png")

      expect(workspace).not_to be_valid
      expect(workspace.errors[:logo_original]).to be_present
    end
  end

  describe "logo_source" do
    it "defaults to initials" do
      workspace = create(:workspace)

      expect(workspace.logo_source).to eq("initials")
    end

    it "accepts upload" do
      workspace = build(:workspace, logo_source: "upload")

      expect(workspace).to be_valid
    end

    it "rejects a source outside upload and initials" do
      workspace = build(:workspace, logo_source: "invalid")

      expect(workspace).not_to be_valid
    end
  end

  describe "#available_logo_sources" do
    it "returns upload and initials" do
      workspace = build(:workspace)

      expect(workspace.available_logo_sources).to eq(%w[upload initials])
    end
  end

  describe "primary_color (integer hue)" do
    it "defaults to the brand hue" do
      workspace = create(:workspace)

      expect(workspace.primary_color).to eq(Identity::DEFAULT_HUE)
    end

    it "accepts a hue inside 0..360" do
      workspace = build(:workspace, primary_color: 180)

      expect(workspace).to be_valid
    end

    it "rejects a hue below 0" do
      workspace = build(:workspace, primary_color: -1)

      expect(workspace).not_to be_valid
    end

    it "rejects a hue above 360" do
      workspace = build(:workspace, primary_color: 361)

      expect(workspace).not_to be_valid
    end

    it "allows nil" do
      workspace = build(:workspace, primary_color: nil)

      expect(workspace).to be_valid
    end
  end
end
