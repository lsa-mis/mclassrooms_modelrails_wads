require "rails_helper"

# Same capability surface as ProfilePolicy (manage_settings): the picker and
# removing the logo are both part of editing the workspace's identity.
RSpec.describe Workspaces::LogoPolicy do
  describe "for owner" do
    it "allows show" do
      policy = policy_for_current_workspace_member(role: :owner)

      expect(policy.show?).to be true
    end

    it "allows destroy" do
      policy = policy_for_current_workspace_member(role: :owner)

      expect(policy.destroy?).to be true
    end
  end

  describe "for an admin" do
    it "allows destroy, as it allows editing the rest of the Profile" do
      policy = policy_for_current_workspace_member(role: :admin)

      expect(policy.destroy?).to be true
    end
  end

  describe "for a plain member" do
    it "denies show" do
      policy = policy_for_current_workspace_member

      expect(policy.show?).to be false
    end

    it "denies destroy" do
      policy = policy_for_current_workspace_member

      expect(policy.destroy?).to be false
    end
  end
end
