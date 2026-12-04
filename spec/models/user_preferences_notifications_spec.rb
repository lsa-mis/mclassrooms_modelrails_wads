require "rails_helper"

RSpec.describe UserPreferences, "notification_preferences columns" do
  describe "notification_preferences default" do
    it "populates a fully-formed JSONB hash on a new row" do
      prefs = create(:user_preferences)

      np = prefs.notification_preferences

      expect(np).to be_a(Hash)
      expect(np.keys).to include("notification_types", "delivery_methods", "quiet_hours", "retention_days")
    end

    it "has quiet_hours.enabled defaulting to false (DND off by default)" do
      prefs = create(:user_preferences)

      expect(prefs.notification_preferences.dig("quiet_hours", "enabled")).to eq false
    end

    it "has email channel enabled at instant frequency by default (digest off)" do
      prefs = create(:user_preferences)

      email = prefs.notification_preferences.dig("delivery_methods", "email")

      expect(email).to eq("enabled" => true, "frequency" => "instant")
    end

    it "has all 5 expected notification_types as booleans" do
      prefs = create(:user_preferences)

      types = prefs.notification_preferences["notification_types"]

      expect(types.keys).to match_array(%w[security account_access workspace_activity project_activity billing])
      types.each_value { |v| expect(v).to be(true).or be(false) }
    end

    it "applies the documented v2 default (everything-on, instant, quiet hours off)" do
      prefs = create(:user_preferences)

      np = prefs.notification_preferences

      # Every category starts on: users tune by exception.
      expect(np["notification_types"]).to eq(
        "security" => true, "account_access" => true, "workspace_activity" => true,
        "project_activity" => true, "billing" => true
      )
      # Both delivery channels on; email is instant (digest opt-in, not default).
      expect(np["delivery_methods"]).to eq(
        "in_app" => { "enabled" => true },
        "email" => { "enabled" => true, "frequency" => "instant" }
      )
      # The schedule ships filled in but disabled, so enabling it is the only step.
      expect(np["quiet_hours"]).to eq(
        "enabled" => false,
        "start" => "22:00",
        "end" => "07:00",
        "allow_urgent" => true,
        "active_days" => %w[monday tuesday wednesday thursday friday saturday sunday]
      )
    end

    it "has retention_days defaulting to 90" do
      prefs = create(:user_preferences)

      expect(prefs.notification_preferences["retention_days"]).to eq 90
    end
  end

  describe "digest_next_due_at column" do
    it "exists and accepts a datetime" do
      prefs = create(:user_preferences)
      target = 12.hours.from_now

      prefs.update!(digest_next_due_at: target)

      expect(prefs.reload.digest_next_due_at).to be_within(1.second).of(target)
    end

    it "is nullable" do
      prefs = create(:user_preferences)

      prefs.update!(digest_next_due_at: nil)

      expect(prefs.reload.digest_next_due_at).to be_nil
    end

    it "has a partial index where digest_next_due_at IS NOT NULL" do
      indexes = ActiveRecord::Base.connection.indexes("user_preferences")

      idx = indexes.find { |i| i.name == "index_user_preferences_on_digest_next_due_at" }

      expect(idx).not_to be_nil
      expect(idx.where).to include("digest_next_due_at IS NOT NULL")
    end
  end

  describe "digest_last_sent_at column" do
    it "exists and accepts a datetime" do
      prefs = create(:user_preferences)
      target = 1.hour.ago

      prefs.update!(digest_last_sent_at: target)

      expect(prefs.reload.digest_last_sent_at).to be_within(1.second).of(target)
    end
  end
end
