require "rails_helper"

RSpec.describe UnreadNotificationSummary do
  describe "#to_h" do
    it "returns count 0 and nil severity when there are no unread notifications" do
      user = create(:user)

      expect(described_class.new(user).to_h).to eq(count: 0, severity: nil)
    end

    it "sums the per-notifier counts and picks the highest-ranked severity" do
      user = create(:user)
      allow(user).to receive(:unread_notification_breakdown).and_return(
        "PasswordChangedNotifier"      => 1, # :danger
        "WorkspaceMemberAddedNotifier" => 2  # :success
      )

      expect(described_class.new(user).to_h).to eq(count: 3, severity: :danger)
    end

    it "ranks warning above info above success" do
      user = create(:user)
      allow(user).to receive(:unread_notification_breakdown).and_return(
        "WorkspaceCapacityApproachingNotifier" => 1, # :warning
        "WorkspaceInvitationResentNotifier"  => 1  # :info
      )

      expect(described_class.new(user).to_h[:severity]).to eq(:warning)
    end

    it "falls back to :info and logs a warning for a stale notifier class" do
      user = create(:user)
      allow(user).to receive(:unread_notification_breakdown).and_return("DeletedNotifier" => 1)
      allow(Rails.logger).to receive(:warn)

      summary = described_class.new(user).to_h

      expect(summary).to eq(count: 1, severity: :info)
      expect(Rails.logger).to have_received(:warn).with(/Stale notifier class.*DeletedNotifier/)
    end

    it "resolves around stale classes without short-circuiting the valid ones" do
      user = create(:user)
      allow(user).to receive(:unread_notification_breakdown).and_return(
        "DeletedNotifierA"             => 1,
        "WorkspaceMemberAddedNotifier" => 1 # :success — outranked by the :info fallback
      )
      allow(Rails.logger).to receive(:warn)

      expect(described_class.new(user).to_h).to eq(count: 2, severity: :info)
    end

    it "queries the unread breakdown exactly once per instance" do
      user = create(:user)
      allow(user).to receive(:unread_notification_breakdown).and_return({})

      described_class.new(user).to_h

      expect(user).to have_received(:unread_notification_breakdown).once
    end
  end

  describe "SEVERITY_RANK" do
    it "ranks danger > warning > info > success and is frozen" do
      expect(described_class::SEVERITY_RANK).to eq(danger: 4, warning: 3, info: 2, success: 1)
      expect(described_class::SEVERITY_RANK).to be_frozen
    end
  end
end
