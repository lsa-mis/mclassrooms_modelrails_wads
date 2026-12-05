require "rails_helper"

RSpec.describe CharacteristicPolicy do
  def member_with_role(slug, workspace)
    user = create(:user)
    create(:membership, user: user, workspace: workspace, role: Role.system_default!(slug))
    user
  end

  describe "#index?" do
    it "allows any signed-in user regardless of role" do
      workspace = create(:workspace)
        Current.workspace = workspace
      admin_user = member_with_role("admin", workspace)
      viewer_user = member_with_role("viewer", workspace)
      no_membership_user = create(:user)
      expect(described_class.new(admin_user, :characteristic).index?).to be true
      expect(described_class.new(viewer_user, :characteristic).index?).to be true
      expect(described_class.new(no_membership_user, :characteristic).index?).to be true
    end

    it "denies a nil (signed-out) user" do
      workspace = create(:workspace)
        Current.workspace = workspace
      expect(described_class.new(nil, :characteristic).index?).to be false
    end
  end

  describe "mutations" do
    it "denies create — no mutations this phase (ApplicationPolicy default-deny)" do
      workspace = create(:workspace)
        Current.workspace = workspace
      admin_user = member_with_role("admin", workspace)
      expect(described_class.new(admin_user, :characteristic).create?).to be false
    end
  end
end
