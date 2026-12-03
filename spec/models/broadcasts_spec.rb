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
