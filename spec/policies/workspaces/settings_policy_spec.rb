require "rails_helper"

RSpec.describe Workspaces::SettingsPolicy do
  describe "for owner" do
    it "allows edit" do
      policy = policy_for_current_workspace_member(role: :owner)

      expect(policy.edit?).to be true
    end

    it "allows update" do
      policy = policy_for_current_workspace_member(role: :owner)

      expect(policy.update?).to be true
    end
  end

  describe "for member" do
    it "denies edit" do
      policy = policy_for_current_workspace_member

      expect(policy.edit?).to be false
    end

    it "denies update" do
      policy = policy_for_current_workspace_member

      expect(policy.update?).to be false
    end
  end
end
