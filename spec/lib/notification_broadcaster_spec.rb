require "rails_helper"

RSpec.describe NotificationBroadcaster do
  describe ".refresh_for (v2 — avatar + hamburger indicator dots + user-menu count row)" do
    it "broadcasts all four v2 surfaces: avatar dot, hamburger dot, menu count row, aria-live" do
      user = create(:user)
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

      described_class.refresh_for(user, announcement_key: "notifications.bell.arrival_announcement")

      # update, never replace: replace strips the frame and freezes the surface (#279).
      expect(Turbo::StreamsChannel).not_to have_received(:broadcast_replace_to)
      expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).exactly(4).times
      expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
        [ user, :notifications ],
        target: "notifications_indicator_avatar",
        partial: "shared/notifications_indicator",
        locals: hash_including(summary: hash_including(:count, :severity), surface: :avatar)
      )
      expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
        [ user, :notifications ],
        target: "notifications_indicator_hamburger",
        partial: "shared/notifications_indicator",
        locals: hash_including(summary: hash_including(:count, :severity), surface: :hamburger)
      )
      expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
        [ user, :notifications ],
        target: "notifications_menu_count_frame",
        partial: "shared/user_menu_notifications_row",
        locals: hash_including(user: user, summary: hash_including(:count, :severity))
      )
      expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
        [ user, :notifications ],
        target: "notifications-live",
        content: I18n.t("notifications.bell.arrival_announcement")
      )
    end

    # D1 frames are deprecated in v2: this guards against their accidental return.
    it "does NOT broadcast to the deprecated D1 frame targets" do
      user = create(:user)
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

      described_class.refresh_for(user, announcement_key: "notifications.bell.arrival_announcement")

      [ "notifications_bell_label_frame",
        "notifications_bell_indicator_frame",
        "notifications_avatar_button_label_frame" ].each do |deprecated_target|
        expect(Turbo::StreamsChannel).not_to have_received(:broadcast_update_to).with(
          anything, hash_including(target: deprecated_target)
        )
      end
    end

    it "uses the announcement key to localize the aria-live content (e.g., read_state_announcement)" do
      user = create(:user)
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

      described_class.refresh_for(user, announcement_key: "notifications.bell.read_state_announcement")

      expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
        [ user, :notifications ],
        target: "notifications-live",
        content: I18n.t("notifications.bell.read_state_announcement")
      )
    end

    # The unread breakdown query must fire once per refresh, though three partials need the summary.
    it "queries the unread breakdown only once and shares the summary across broadcasts" do
      user = create(:user)
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)
      allow(user).to receive(:unread_notification_breakdown).and_call_original

      described_class.refresh_for(user, announcement_key: "notifications.bell.arrival_announcement")

      expect(user).to have_received(:unread_notification_breakdown).once
    end

    # Inherits the same swallow-log-report contract from PR #97.
    it "swallows + logs + reports broadcast adapter errors so callers aren't blocked" do
      user = create(:user)
      error = StandardError.new("cable down")
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to).and_raise(error)
      allow(Rails.logger).to receive(:warn)
      allow(Rails.error).to receive(:report)

      expect {
        described_class.refresh_for(user, announcement_key: "notifications.bell.arrival_announcement")
      }.not_to raise_error

      expect(Rails.logger).to have_received(:warn).with(/cable down/).at_least(:once)
      expect(Rails.error).to have_received(:report).with(error, hash_including(handled: true)).at_least(:once)
    end

    # Each surface is independent: a failure on one broadcast must not abort the others.
    it "continues other broadcasts when one fails (per-broadcast rescue)" do
      user = create(:user)
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_update_to).with(
        anything, hash_including(target: "notifications_indicator_avatar")
      ).and_raise(StandardError, "simulated cable failure")
      allow(Rails.logger).to receive(:warn)

      expect {
        described_class.refresh_for(user, announcement_key: "notifications.bell.arrival_announcement")
      }.not_to raise_error

      %w[notifications_indicator_hamburger notifications_menu_count_frame notifications-live].each do |surviving_target|
        expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
          anything, hash_including(target: surviving_target)
        ).at_least(:once)
      end
      expect(Rails.logger).to have_received(:warn).with(/notification broadcast failed.*indicator_avatar/).once
    end
  end
end
