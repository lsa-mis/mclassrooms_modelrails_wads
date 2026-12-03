require "rails_helper"

RSpec.describe Settings::NotificationPreferencesPolicy do
  describe "for an authenticated user" do
    it "allows edit" do
      user = create(:user)
      preferences = user.create_preferences!

      expect(described_class.new(user, preferences).edit?).to be true
    end

    it "allows update" do
      user = create(:user)
      preferences = user.create_preferences!

      expect(described_class.new(user, preferences).update?).to be true
    end
  end

  describe "for a nil user (unauthenticated)" do
    it "denies edit" do
      preferences = create(:user).create_preferences!

      expect(described_class.new(nil, preferences).edit?).to be false
    end

    it "denies update" do
      preferences = create(:user).create_preferences!

      expect(described_class.new(nil, preferences).update?).to be false
    end
  end
end
