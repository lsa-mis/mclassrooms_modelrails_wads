require "rails_helper"

# Defense-in-depth against the cross-workspace authorization footgun.
#
# Tenant isolation in this template is compositional, not ambient: `Tenanted`
# installs NO `default_scope` (see app/docs/developer/extending.md), so a record
# is kept in-workspace only because controllers resolve it through the
# request's own workspace (`@workspace.projects...`). If a controller ever loads
# a Tenanted record unscoped (`Project.find(params[:id])`), the record can
# belong to a workspace the user is not a member of — yet `ApplicationPolicy#can?`
# keys its permission check off `Current.workspace`, so a user with a privileged
# role in THEIR workspace would be authorized to act on a FOREIGN record.
#
# This spec pins the guard that closes that gap: permission checks that flow
# through workspace membership must fail closed when the record does not belong
# to `Current.workspace`.
RSpec.describe "Cross-workspace authorization guard" do
  # An owner holds every workspace-level permission, in the current workspace only.
  def owner_of_current_workspace
    Current.workspace = create(:workspace)
    create(:membership, :owner, workspace: Current.workspace).user
  end

  context "when a Tenanted record belongs to a different workspace" do
    # Stands in for an unscoped load: the user has no membership where this lives.
    def foreign_project
      create(:project, workspace: create(:workspace), created_by: create(:user))
    end

    it "denies a manage_workspace-gated action on the foreign record" do
      owner = owner_of_current_workspace
      project = foreign_project

      # Without the guard, can?("manage_workspace") reads the HOME membership
      # (owner) and authorizes archiving a project in a foreign workspace.
      expect(ProjectPolicy.new(owner, project).archive?).to be false
    end

    it "denies destroy on the foreign record" do
      owner = owner_of_current_workspace
      project = foreign_project

      expect(ProjectPolicy.new(owner, project).destroy?).to be false
    end
  end

  context "when the Tenanted record belongs to Current.workspace" do
    # Regression guard: same-workspace authorization must keep working.
    it "still allows a manage_workspace-gated action" do
      owner = owner_of_current_workspace
      project = create(:project, workspace: Current.workspace, created_by: owner)

      expect(ProjectPolicy.new(owner, project).archive?).to be true
    end
  end
end
