require "rails_helper"

RSpec.describe ResourcePolicy do
  def project_in_current_workspace(creator_traits = [ :owner ])
    workspace = create(:workspace)
    Current.workspace = workspace
    creator = create(:membership, *creator_traits, workspace: workspace).user
    create(:project, workspace: workspace, created_by: creator)
  end

  def project_member(project, *traits)
    user = create(:membership, workspace: project.workspace).user
    create(:project_membership, *traits, project: project, user: user)
    user
  end

  def resource_by_editor(project, editor = project_member(project))
    create(:resource, project: project, created_by: editor)
  end

  describe "for editor (resource creator)" do
    def policy_for_resource_creator
      resource = resource_by_editor(project_in_current_workspace)
      described_class.new(resource.created_by, resource)
    end

    it "allows show" do
      policy = policy_for_resource_creator

      expect(policy.show?).to be true
    end

    it "allows create" do
      policy = policy_for_resource_creator

      expect(policy.create?).to be true
    end

    it "allows update own resource" do
      policy = policy_for_resource_creator

      expect(policy.update?).to be true
    end

    it "allows destroy own resource" do
      policy = policy_for_resource_creator

      expect(policy.destroy?).to be true
    end

    it "allows reposition" do
      policy = policy_for_resource_creator

      expect(policy.reposition?).to be true
    end
  end

  describe "for viewer" do
    def policy_for_viewer
      project = project_in_current_workspace
      viewer = project_member(project, :viewer)
      described_class.new(viewer, resource_by_editor(project))
    end

    it "allows show" do
      policy = policy_for_viewer

      expect(policy.show?).to be true
    end

    it "denies create" do
      policy = policy_for_viewer

      expect(policy.create?).to be false
    end

    it "denies update" do
      policy = policy_for_viewer

      expect(policy.update?).to be false
    end

    it "denies reposition" do
      policy = policy_for_viewer

      expect(policy.reposition?).to be false
    end
  end

  describe "for project creator" do
    def policy_for_project_creator
      project = project_in_current_workspace([])
      described_class.new(project.created_by, resource_by_editor(project))
    end

    it "allows update anyone's resource" do
      policy = policy_for_project_creator

      expect(policy.update?).to be true
    end

    it "allows destroy anyone's resource" do
      policy = policy_for_project_creator

      expect(policy.destroy?).to be true
    end
  end

  describe "for non-project-member" do
    it "denies show" do
      project = project_in_current_workspace
      resource = resource_by_editor(project)
      outsider = create(:membership, workspace: project.workspace).user

      expect(described_class.new(outsider, resource).show?).to be false
    end
  end

  describe "workspace owner can destroy" do
    it "allows destroy via manage_workspace" do
      project = project_in_current_workspace
      resource = resource_by_editor(project)
      owner = create(:membership, :owner, workspace: project.workspace).user

      expect(described_class.new(owner, resource).destroy?).to be true
    end
  end

  # index?/create? authorize against the class, so the project comes from the
  # Current.project fallback rather than from the record.
  describe "when the record is the class (Current.project fallback)" do
    it "allows a project member to index" do
      project = project_in_current_workspace
      Current.project = project
      editor = project_member(project)

      expect(described_class.new(editor, Resource).index?).to be true
    end

    it "denies a workspace member who is not on the project" do
      project = project_in_current_workspace
      Current.project = project
      outsider = create(:membership, workspace: project.workspace).user

      expect(described_class.new(outsider, Resource).index?).to be false
    end
  end
end
