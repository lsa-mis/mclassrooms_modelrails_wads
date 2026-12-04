require "rails_helper"

RSpec.describe WorkspacePolicy do
  def policy_for_member(*traits, workspace: create(:workspace))
    user = create(:user)
    create(:membership, *traits, user: user, workspace: workspace)
    Current.workspace = workspace
    described_class.new(user, workspace)
  end

  def policy_for_home_owner
    policy_for_member(:owner, workspace: create(:workspace, personal: true))
  end

  describe "for owner" do
    it "allows show" do
      policy = policy_for_member(:owner)

      expect(policy.show?).to be true
    end

    it "allows update" do
      policy = policy_for_member(:owner)

      expect(policy.update?).to be true
    end

    it "allows destroy" do
      policy = policy_for_member(:owner)

      expect(policy.destroy?).to be true
    end

    it "allows archive" do
      policy = policy_for_member(:owner)

      expect(policy.archive?).to be true
    end

    it "allows unarchive" do
      policy = policy_for_member(:owner)

      expect(policy.unarchive?).to be true
    end
  end

  describe "for member" do
    it "allows show" do
      policy = policy_for_member

      expect(policy.show?).to be true
    end

    it "denies update" do
      policy = policy_for_member

      expect(policy.update?).to be false
    end

    it "denies destroy" do
      policy = policy_for_member

      expect(policy.destroy?).to be false
    end

    it "denies archive" do
      policy = policy_for_member

      expect(policy.archive?).to be false
    end

    it "denies unarchive" do
      policy = policy_for_member

      expect(policy.unarchive?).to be false
    end
  end

  describe "for any authenticated user" do
    it "allows index" do
      policy = described_class.new(create(:user), Workspace)

      expect(policy.index?).to be true
    end

    it "allows create" do
      policy = described_class.new(create(:user), Workspace)

      expect(policy.create?).to be true
    end
  end

  describe "for viewer" do
    it "allows show" do
      policy = policy_for_member(:viewer)

      expect(policy.show?).to be true
    end

    it "denies update" do
      policy = policy_for_member(:viewer)

      expect(policy.update?).to be false
    end

    it "denies destroy" do
      policy = policy_for_member(:viewer)

      expect(policy.destroy?).to be false
    end
  end

  describe "home-workspace exemption" do
    it "denies archive on a personal (home) workspace even for an owner" do
      policy = policy_for_home_owner

      expect(policy.archive?).to be false
    end

    it "denies unarchive on a personal (home) workspace even for an owner" do
      policy = policy_for_home_owner

      expect(policy.unarchive?).to be false
    end

    it "denies destroy on a personal (home) workspace even for an owner" do
      policy = policy_for_home_owner

      expect(policy.destroy?).to be false
    end
  end

  # Fork divergence (MiClassrooms, 2026-07-17): under the SHARED (directory)
  # posture the workspace dashboard is admin-only — only directory admins
  # (owner/admin slugs) may show? it. Every other posture (including the default
  # test env exercised above) keeps the member-visible dashboard. See
  # WorkspacePolicy#show? and ApplicationController#not_authorized_redirect_path.
  describe "show? under the shared (directory) posture" do
    def seat(workspace, role_slug = nil)
      attributes = role_slug ? { role: Role.system_default!(role_slug) } : {}
      create(:user).tap { |user| create(:membership, user: user, workspace: workspace, **attributes) }
    end

    it "allows directory admins (owner, admin) to view the dashboard" do
      allow(TenancyConfig).to receive(:shared?).and_return(true)
      workspace = create(:workspace)
      Current.workspace = workspace
      owner = create(:user).tap { |user| create(:membership, :owner, user: user, workspace: workspace) }
      admin = seat(workspace, "admin")

      expect(described_class.new(owner, workspace).show?).to be true
      expect(described_class.new(admin, workspace).show?).to be true
    end

    it "denies non-admin members and viewers (the dashboard is an admin surface)" do
      allow(TenancyConfig).to receive(:shared?).and_return(true)
      workspace = create(:workspace)
      Current.workspace = workspace
      member = seat(workspace)
      viewer = seat(workspace, "viewer")

      expect(described_class.new(member, workspace).show?).to be false
      expect(described_class.new(viewer, workspace).show?).to be false
    end
  end
end
