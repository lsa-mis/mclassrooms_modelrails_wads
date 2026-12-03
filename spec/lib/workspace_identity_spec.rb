require "rails_helper"

RSpec.describe WorkspaceIdentity do
  def build_workspace
    create(:workspace, name: "Acme Rockets")
  end

  def build_identity
    build_workspace.identity
  end

  def build_identity_with_image
    create(:workspace, :with_logo).identity
  end

  def expected_initials
    "AR"
  end

  it_behaves_like "an identity read surface"

  it "is returned by Workspace#identity" do
    workspace = build_workspace

    expect(workspace.identity).to be_a(described_class)
  end

  describe "attribute mapping" do
    it "maps image/source to the logo attributes" do
      identity = build_identity_with_image

      expect(identity.image).to be_attached
      expect(identity.source).to eq("upload")
    end
  end

  describe "#gravatar_url" do
    it "is always nil — workspaces have no email address" do
      identity = build_identity

      expect(identity.gravatar_url).to be_nil
      expect(identity.gravatar_url(size: 64)).to be_nil
    end
  end

  describe "#available_sources" do
    it "returns upload and initials" do
      identity = build_identity

      expect(identity.available_sources).to eq(%w[upload initials])
    end
  end
end
