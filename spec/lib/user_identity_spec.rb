require "rails_helper"

RSpec.describe UserIdentity do
  def build_user
    create(:user, first_name: "Ada", last_name: "Lovelace", primary_color: nil)
  end

  def build_identity
    build_user.identity
  end

  def build_identity_with_image
    create(:user, :with_avatar).identity
  end

  def expected_initials
    "AL"
  end

  it_behaves_like "an identity read surface"

  it "is returned by User#identity" do
    user = build_user

    expect(user.identity).to be_a(described_class)
  end

  describe "attribute mapping" do
    it "maps source to the avatar source" do
      identity = build_identity_with_image

      expect(identity.source).to eq("upload")
    end
  end

  describe "#hue" do
    it "returns primary_color when set" do
      user = build_user
      user.update!(primary_color: 270)

      expect(user.identity.hue).to eq(270)
    end
  end

  describe "#gravatar_url" do
    it "returns nil when gravatar is not an available source (never contradicts available_sources)" do
      user = build_user
      user.update_columns(has_gravatar: false)

      expect(user.identity.gravatar_url).to be_nil
    end

    it "delegates with the requested size when gravatar is available" do
      gravatar_user = create(:user, :with_gravatar)

      expect(gravatar_user.identity.available_sources).to include("gravatar")
      expect(gravatar_user.identity.gravatar_url(size: 64)).to include("s=64")
    end

    it "defaults to size 256" do
      gravatar_user = create(:user, :with_gravatar)

      expect(gravatar_user.identity.gravatar_url).to include("s=256")
    end
  end

  describe "#available_sources" do
    it "returns upload and initials without gravatar" do
      identity = build_identity

      expect(identity.available_sources).to eq(%w[upload initials])
    end
  end

  describe "#image_url (source-specific cases)" do
    it "returns the gravatar URL at the requested size when gravatar is available" do
      gravatar_user = create(:user, :with_gravatar)
      gravatar_user.update_columns(avatar_source: "gravatar")

      url = gravatar_user.identity.image_url(size: 64) { raise "resolver must not run for gravatar" }

      expect(url).to include("gravatar.com").and include("s=64")
    end

    it "is nil for a gravatar source that is no longer available (consistency gate)" do
      user = build_user
      user.update_columns(avatar_source: "gravatar", has_gravatar: false)

      expect(user.identity.image_url(size: 64) { raise "resolver must not run" }).to be_nil
    end

    it "is nil for an upload source whose image was purged" do
      user = build_user
      user.update_columns(avatar_source: "upload")

      expect(user.identity.image_url(size: 64) { raise "resolver must not run" }).to be_nil
    end
  end

  describe "#remote_image?" do
    it "is true only for the gravatar source (remote fetches render lazily)" do
      gravatar_user = create(:user, :with_gravatar)
      gravatar_user.update_columns(avatar_source: "gravatar")
      initials_identity = build_identity

      expect(gravatar_user.identity.remote_image?).to be(true)
      expect(initials_identity.remote_image?).to be(false)
    end
  end

  describe "#custom_hue (custom value)" do
    it "returns the custom hue when primary_color differs from the default" do
      user = build_user
      user.update!(primary_color: 270)

      expect(user.identity.custom_hue).to eq(270)
    end
  end
end
