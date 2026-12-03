require "rails_helper"

RSpec.describe ProjectPolicy do
  def project_created_by_member(*traits)
    workspace = create(:workspace)
    Current.workspace = workspace
    creator = create(:membership, *traits, workspace: workspace).user
    create(:project, workspace: workspace, created_by: creator)
  end

  def workspace_member(project, *traits)
    create(:membership, *traits, workspace: project.workspace).user
  end

  def project_editor(project)
    editor = workspace_member(project)
    create(:project_membership, project: project, user: editor)
    editor
  end

  describe "for project creator" do
    def policy_for_creator
      project = project_created_by_member
      described_class.new(project.created_by, project)
    end

    it "allows show" do
      policy = policy_for_creator

      expect(policy.show?).to be true
    end

    it "allows update" do
      policy = policy_for_creator

      expect(policy.update?).to be true
    end

    it "allows destroy" do
      policy = policy_for_creator

      expect(policy.destroy?).to be true
    end

    it "allows archive" do
      policy = policy_for_creator

      expect(policy.archive?).to be true
    end

    it "allows unarchive" do
      policy = policy_for_creator

      expect(policy.unarchive?).to be true
    end
  end

  describe "for project editor" do
    def policy_for_editor
      project = project_created_by_member(:owner)
      described_class.new(project_editor(project), project)
    end

    it "allows show" do
      policy = policy_for_editor

      expect(policy.show?).to be true
    end

    it "denies update" do
      policy = policy_for_editor

      expect(policy.update?).to be false
    end

    it "denies destroy" do
      policy = policy_for_editor

      expect(policy.destroy?).to be false
    end

    it "denies archive" do
      policy = policy_for_editor

      expect(policy.archive?).to be false
    end

    it "denies unarchive" do
      policy = policy_for_editor

      expect(policy.unarchive?).to be false
    end
  end

  describe "for workspace member not in project" do
    def policy_for_outsider
      project = project_created_by_member(:owner)
      described_class.new(workspace_member(project), project)
    end

    it "allows index" do
      policy = policy_for_outsider

      expect(policy.index?).to be true
    end

    it "denies show" do
      policy = policy_for_outsider

      expect(policy.show?).to be false
    end

    it "allows create" do
      policy = policy_for_outsider

      expect(policy.create?).to be true
    end
  end

  describe "workspace owner (not project member) can destroy" do
    it "allows destroy via manage_workspace permission" do
      project = project_created_by_member(:owner)
      owner = workspace_member(project, :owner)

      expect(described_class.new(owner, project).destroy?).to be true
    end
  end

  describe "#manage_clientside?" do
    it "allows the project's creator whose workspace role cannot manage members" do
      project = project_created_by_member

      expect(described_class.new(project.created_by, project).manage_clientside?).to be true
    end

    it "allows an admin outside the project" do
      project = project_created_by_member
      admin = workspace_member(project, :admin)

      expect(described_class.new(admin, project).manage_clientside?).to be true
    end

    it "denies a project member who is not the creator" do
      project = project_created_by_member(:owner)
      editor = project_editor(project)

      expect(described_class.new(editor, project).manage_clientside?).to be false
    end

    it "denies a workspace member outside the project" do
      project = project_created_by_member(:owner)
      outsider = workspace_member(project)

      expect(described_class.new(outsider, project).manage_clientside?).to be false
    end
  end

  describe "Scope" do
    def resolved_for(user, workspace)
      Current.workspace = workspace
      ProjectPolicy::Scope.new(user, Project).resolve.to_a
    end

    it "lists only the projects a plain member belongs to" do
      mine = project_created_by_member
      workspace = mine.workspace
      other = create(:project, workspace: workspace, created_by: create(:membership, workspace: workspace).user)

      expect(resolved_for(mine.created_by, workspace)).to eq([ mine ])
      expect(resolved_for(mine.created_by, workspace)).not_to include(other)
    end

    it "lists every project to a workspace manager who belongs to none" do
      first = project_created_by_member
      workspace = first.workspace
      second = create(:project, workspace: workspace, created_by: first.created_by)
      owner = workspace_member(first, :owner)

      expect(resolved_for(owner, workspace)).to contain_exactly(first, second)
    end
  end
end
