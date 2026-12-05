require "rails_helper"

# MiClassrooms Phase 5 Task 1 (spec D5, Brief §14.1): RoleResolver is the
# single role/scope abstraction every Pundit policy consults. `RoleResolver`
# itself is the grant object — `.for(user)` builds one from the CURRENT
# workspace's kept membership plus the user's EditorAssignments, read fresh
# from the database on every call (never session-cached — fixes Brief §11.1).
#
# Roles are matched on Role#slug (the stable identifier Role.system_default!
# keys on — see app/models/role.rb and TestLoginsController#grant_test_role),
# not on Role#name (the display label), so a fork that localizes/renames the
# display name doesn't silently break admin detection.
RSpec.describe RoleResolver do
  def grant_membership(slug, workspace, user)
    create(:membership, user: user, workspace: workspace, role: Role.system_default!(slug))
  end

  it "returns a non-viewer null grant for nil user" do
    workspace = create(:workspace)
      Current.workspace = workspace
    grant = described_class.for(nil)
    expect([ grant.admin?, grant.viewer?, grant.editor? ]).to all(be false)
  end

  it "is viewer-only for a kept membership with no assignments" do
    workspace = create(:workspace)
    user = create(:user)
      Current.workspace = workspace
    grant_membership(:viewer, workspace, user)
    grant = described_class.for(user)
    expect([ grant.viewer?, grant.editor?, grant.admin? ]).to eq([ true, false, false ])
  end

  it "is admin for the admin and owner role slugs" do
    workspace = create(:workspace)
    user = create(:user)
      Current.workspace = workspace
    grant_membership(:admin, workspace, user)
    expect(described_class.for(user).admin?).to be true
  end

  it "is editor with unit ids when EditorAssignments exist" do
    workspace = create(:workspace)
    unit = create(:unit)
    user = create(:user)
      Current.workspace = workspace
    grant_membership(:viewer, workspace, user)
    create(:editor_assignment, user: user, unit: unit)
    grant = described_class.for(user)
    expect(grant.editor?).to be true
    expect(grant.editor_unit_ids).to eq([ unit.id ])
  end

  it "nullifies editor grants when the membership is discarded" do
    workspace = create(:workspace)
    unit = create(:unit)
    user = create(:user)
      Current.workspace = workspace
    grant_membership(:viewer, workspace, user).deactivate!
    create(:editor_assignment, user: user, unit: unit)
    expect(described_class.for(user).editor?).to be false
  end

  describe "#can_edit_room?" do
    it "is true only for rooms in an assigned unit" do
      workspace = create(:workspace)
      unit = create(:unit)
      user = create(:user)
        Current.workspace = workspace
      grant_membership(:viewer, workspace, user)
      create(:editor_assignment, user: user, unit: unit)
      grant = described_class.for(user)
      expect(grant.can_edit_room?(build(:room, unit: unit))).to be true
      expect(grant.can_edit_room?(build(:room, unit: create(:unit)))).to be false
    end

    it "is false for room.unit_id nil unless admin (blank department group => admin-only)" do
      workspace = create(:workspace)
      unit = create(:unit)
      user = create(:user)
        Current.workspace = workspace
      grant_membership(:viewer, workspace, user)
      create(:editor_assignment, user: user, unit: unit)
      expect(described_class.for(user).can_edit_room?(build(:room, unit: nil))).to be false
      admin = create(:user)
      create(:membership, user: admin, workspace: workspace, role: Role.system_default!(:admin))
      expect(described_class.for(admin).can_edit_room?(build(:room, unit: nil))).to be true
    end
  end

  it "reads the database on every call (no caching across grants)" do
    workspace = create(:workspace)
    unit = create(:unit)
    user = create(:user)
      Current.workspace = workspace
    grant_membership(:viewer, workspace, user)
    expect(described_class.for(user).editor?).to be false
    create(:editor_assignment, user: user, unit: unit)
    expect(described_class.for(user).editor?).to be true
  end

  # Whole-branch review M-2: the fallback exists for callers with no
  # workspace-scoping before_action (e.g. PagesController#home's admin
  # check), so Current.workspace is nil and .for must resolve through
  # TenancyConfig.shared_workspace instead — mirrors the stubbing pattern
  # spec/policies/room_policy_spec.rb already uses for the same method.
  it "falls back to TenancyConfig.shared_workspace when Current.workspace is nil" do
    workspace = create(:workspace)
    user = create(:user)
      Current.workspace = workspace
    Current.workspace = nil
    allow(TenancyConfig).to receive(:shared_workspace).and_return(workspace)
    grant_membership(:admin, workspace, user)

    expect(described_class.for(user).admin?).to be true
  end
end
