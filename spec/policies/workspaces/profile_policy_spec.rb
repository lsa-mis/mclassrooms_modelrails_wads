require "rails_helper"

RSpec.describe Workspaces::ProfilePolicy do
  def policy_for_non_member
    workspace = create(:workspace)
    Current.workspace = workspace
    described_class.new(create(:user), workspace)
  end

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

  describe "for admin" do
    it "allows edit" do
      policy = policy_for_current_workspace_member(role: :admin)

      expect(policy.edit?).to be true
    end

    it "allows update" do
      policy = policy_for_current_workspace_member(role: :admin)

      expect(policy.update?).to be true
    end
  end

  describe "for member (no manage_settings)" do
    it "denies edit" do
      policy = policy_for_current_workspace_member

      expect(policy.edit?).to be false
    end

    it "denies update" do
      policy = policy_for_current_workspace_member

      expect(policy.update?).to be false
    end
  end

  describe "for non-member" do
    it "denies edit" do
      policy = policy_for_non_member

      expect(policy.edit?).to be false
    end

    it "denies update" do
      policy = policy_for_non_member

      expect(policy.update?).to be false
    end
  end
end
