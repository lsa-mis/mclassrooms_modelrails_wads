require "rails_helper"

RSpec.describe Tenanted, type: :model do
  # Use Project as the host model (includes Tenanted)

  describe ".for_current_workspace" do
    it "filters by Current.workspace" do
      user = create(:user)
      workspace = create(:workspace)
      own_project = create(:project, workspace: workspace, created_by: user)
      other_project = create(:project, workspace: create(:workspace), created_by: user)

      Current.workspace = workspace

      expect(Project.for_current_workspace).to include(own_project)
      expect(Project.for_current_workspace).not_to include(other_project)
    end

    it "returns none when Current.workspace is nil" do
      create(:project)

      Current.workspace = nil

      expect(Project.for_current_workspace).to be_empty
    end
  end
end
