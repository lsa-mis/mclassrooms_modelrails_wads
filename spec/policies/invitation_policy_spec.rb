require "rails_helper"

RSpec.describe InvitationPolicy do
  def policy_for_member(*traits)
    workspace = create(:workspace)
    Current.workspace = workspace
    user = create(:user)
    create(:membership, *traits, user: user, workspace: workspace)
    described_class.new(user, create(:invitation, invitable: workspace))
  end

  describe "for owner" do
    it "allows index" do
      policy = policy_for_member(:owner)

      expect(policy.index?).to be true
    end

    it "allows create" do
      policy = policy_for_member(:owner)

      expect(policy.create?).to be true
    end

    it "allows destroy" do
      policy = policy_for_member(:owner)

      expect(policy.destroy?).to be true
    end

    it "allows resend" do
      policy = policy_for_member(:owner)

      expect(policy.resend?).to be true
    end
  end

  describe "for member" do
    it "allows index" do
      policy = policy_for_member

      expect(policy.index?).to be true
    end

    it "denies create" do
      policy = policy_for_member

      expect(policy.create?).to be false
    end

    it "denies destroy" do
      policy = policy_for_member

      expect(policy.destroy?).to be false
    end
  end

  describe "for viewer" do
    it "allows index" do
      policy = policy_for_member(:viewer)

      expect(policy.index?).to be true
    end

    it "denies create" do
      policy = policy_for_member(:viewer)

      expect(policy.create?).to be false
    end

    it "denies destroy" do
      policy = policy_for_member(:viewer)

      expect(policy.destroy?).to be false
    end

    it "denies resend" do
      policy = policy_for_member(:viewer)

      expect(policy.resend?).to be false
    end
  end
end
