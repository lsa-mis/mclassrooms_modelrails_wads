require "rails_helper"

RSpec.describe TenancyConfig do
  def stub_onboarding(mode)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(mode)
  end

  def stub_shared_onboarding(slug)
    stub_onboarding(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(slug)
  end

  describe "defaults" do
    it "defaults onboarding to :personal" do
      expect(described_class.onboarding).to eq(:personal)
      expect(described_class).to be_personal
      expect(described_class).not_to be_shared
    end

    it "defaults workspace_creation to enabled" do
      expect(described_class).to be_workspace_creation_enabled
    end

    it "has no shared workspace slug by default" do
      expect(described_class.shared_workspace_slug).to be_nil
      expect(described_class.shared_workspace).to be_nil
    end
  end

  describe "under :shared onboarding" do
    it "reports shared? true" do
      workspace = create(:workspace, slug: "acme", personal: false)
      stub_shared_onboarding(workspace.slug)

      expect(described_class).to be_shared
      expect(described_class).not_to be_personal
    end

    it "resolves the shared workspace by slug" do
      workspace = create(:workspace, slug: "acme", personal: false)
      stub_shared_onboarding(workspace.slug)

      expect(described_class.shared_workspace).to eq(workspace)
    end

    it "returns nil when the configured slug doesn't match any workspace" do
      create(:workspace, slug: "acme", personal: false)
      stub_shared_onboarding("does-not-exist")

      expect(described_class.shared_workspace).to be_nil
    end
  end

  describe "under :none onboarding" do
    it "reports onboarding as :none" do
      stub_onboarding(:none)

      expect(described_class.onboarding).to eq(:none)
    end

    it "reports neither personal? nor shared?" do
      stub_onboarding(:none)

      expect(described_class).not_to be_personal
      expect(described_class).not_to be_shared
    end

    it "resolves no shared workspace" do
      stub_onboarding(:none)

      expect(described_class.shared_workspace).to be_nil
    end
  end

  describe ".none?" do
    it "is true when onboarding is :none" do
      stub_onboarding(:none)

      expect(described_class.none?).to be(true)
    end

    it "is false otherwise" do
      stub_onboarding(:personal)

      expect(described_class.none?).to be(false)
    end
  end

  describe "workspace_creation_enabled?" do
    it "is false when configured :disabled" do
      allow(Rails.configuration.x.tenancy).to receive(:workspace_creation).and_return(:disabled)

      expect(described_class).not_to be_workspace_creation_enabled
    end
  end
end
