require "rails_helper"

RSpec.describe "Turbo Stream broadcasts" do
  def stream_name_for(record) = record.to_gid_param

  describe "workspace-level broadcasts" do
    it "Workspace broadcasts refresh on update" do
      workspace = create(:workspace)

      expect { workspace.update!(name: "Updated Name") }
        .to have_broadcasted_to(stream_name_for(workspace)).exactly(:once)
    end

    it "Membership broadcasts refresh on create" do
      workspace = create(:workspace)
      membership = build(:membership, user: create(:user), workspace: workspace)

      expect { membership.save! }
        .to have_broadcasted_to(stream_name_for(workspace)).exactly(:once)
    end

    it "Invitation broadcasts refresh on update" do
      workspace = create(:workspace)
      invitation = create(:invitation, invitable: workspace)

      expect { invitation.decline! }
        .to have_broadcasted_to(stream_name_for(workspace)).exactly(:once)
    end

    it "Project broadcasts refresh to workspace on create" do
      workspace = create(:workspace)
      user = create(:user)
      create(:membership, user: user, workspace: workspace)
      project = workspace.projects.build(name: "New", created_by: user)

      expect { project.save! }
        .to have_broadcasted_to(stream_name_for(workspace)).exactly(:once)
    end
  end

  describe "project-level broadcasts" do
    def project_with_member(workspace)
      user = create(:user)
      create(:membership, user: user, workspace: workspace)
      create(:project, workspace: workspace, created_by: user)
    end

    it "Resource broadcasts refresh to project on create" do
      project = project_with_member(create(:workspace))
      resource = project.resources.build(title: "Test", resourceable: Document.create!, created_by: project.created_by)

      expect { resource.save! }
        .to have_broadcasted_to(stream_name_for(project)).exactly(:once)
    end

    it "ProjectMembership broadcasts refresh to project on create" do
      workspace = create(:workspace)
      project = project_with_member(workspace)
      new_member = create(:user)
      create(:membership, user: new_member, workspace: workspace)
      project_membership = project.project_memberships.build(user: new_member, role: "editor")

      expect { project_membership.save! }
        .to have_broadcasted_to(stream_name_for(project)).exactly(:once)
    end
  end

  describe "broadcast resilience" do
    it "does not break on broadcast failure" do
      workspace = create(:workspace)
      allow(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).and_raise(StandardError, "Redis down")

      expect { workspace.update!(name: "Still works") }.not_to raise_error

      expect(Turbo::StreamsChannel).to have_received(:broadcast_refresh_to)
      expect(workspace.reload.name).to eq("Still works")
    end
  end
end
