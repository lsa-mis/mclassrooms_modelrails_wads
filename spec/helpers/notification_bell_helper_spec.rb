require "rails_helper"

RSpec.describe NotificationBellHelper, type: :helper do
  describe "#unread_notification_summary" do
    it "returns count 0 and nil severity when there are no unread notifications" do
      user = create(:user)

      expect(helper.unread_notification_summary(user)).to eq(count: 0, severity: nil)
    end

    it "returns the total count and the highest severity present" do
      user = create(:user)

      # danger
      PasswordChangedNotifier.with(record: user).deliver(user)

      # warning — user must be a workspace owner to receive
      warning_workspace = create(:workspace)
      create(:membership, :owner, user: user, workspace: warning_workspace)
      WorkspaceCapacityApproachingNotifier
        .with(record: warning_workspace, metric: :members, current: 8, limit: 10)
        .deliver(user)

      # success — added_user is the added Membership.user
      success_workspace = create(:workspace)
      added_membership = create(:membership, user: user, workspace: success_workspace)
      WorkspaceMemberAddedNotifier.with(record: added_membership).deliver(user)

      result = helper.unread_notification_summary(user)

      expect(result[:count]).to eq(3)
      expect(result[:severity]).to eq(:danger)
    end

    it "ranks warning above info above success" do
      user = create(:user)
      warning_workspace = create(:workspace)
      create(:membership, :owner, user: user, workspace: warning_workspace)
      WorkspaceCapacityApproachingNotifier
        .with(record: warning_workspace, metric: :members, current: 8, limit: 10)
        .deliver(user)
      invitation = create(:invitation, email: user.email_address)
      WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)

      result = helper.unread_notification_summary(user)

      expect(result[:severity]).to eq(:warning)
    end

    it "memoizes the summary so repeated calls in one render pass hit the DB once" do
      user = create(:user)
      allow(UnreadNotificationSummary).to receive(:new).and_call_original

      2.times { helper.unread_notification_summary(user) }

      expect(UnreadNotificationSummary).to have_received(:new).once
    end

    it "keys the memo by user, not globally" do
      user = create(:user)
      other_user = create(:user)
      PasswordChangedNotifier.with(record: user).deliver(user)

      expect(helper.unread_notification_summary(user)[:count]).to eq(1)
      expect(helper.unread_notification_summary(other_user)[:count]).to eq(0)
    end

    it "defaults to :info severity when a notifier class is missing" do
      user = create(:user)
      # Simulate orphaned notifier row by stubbing the breakdown directly.
      allow(user).to receive(:unread_notification_breakdown).and_return("DeletedNotifier" => 1)
      allow(Rails.logger).to receive(:warn)

      result = helper.unread_notification_summary(user)

      expect(result[:severity]).to eq(:info)
      expect(result[:count]).to eq(1)
      expect(Rails.logger).to have_received(:warn).once
      expect(Rails.logger).to have_received(:warn).with(/Stale notifier class.*DeletedNotifier/)
    end

    it "logs a warning for each stale notifier class and resolves around them" do
      user = create(:user)
      # WorkspaceMemberAdded is :success and stale classes fall back to :info, which
      # ranks higher, so :info proves the resolver kept going past the first stale one.
      allow(user).to receive(:unread_notification_breakdown).and_return(
        "DeletedNotifierA"             => 1,
        "DeletedNotifierB"             => 2,
        "WorkspaceMemberAddedNotifier" => 1
      )
      allow(Rails.logger).to receive(:warn)

      result = helper.unread_notification_summary(user)

      expect(result[:severity]).to eq(:info)
      expect(result[:count]).to eq(4)
      expect(Rails.logger).to have_received(:warn).twice
      expect(Rails.logger).to have_received(:warn).with(/Stale notifier class.*DeletedNotifierA/)
      expect(Rails.logger).to have_received(:warn).with(/Stale notifier class.*DeletedNotifierB/)
    end
  end

  describe "#notification_bell_classes" do
    it "returns text-danger with dark:text-danger-strong override for :danger" do
      expect(helper.notification_bell_classes(:danger)).to eq(icon: "text-danger dark:text-danger-strong")
    end

    it "returns the info classes for an unknown severity" do
      expect(helper.notification_bell_classes(:unknown)).to eq(icon: "text-info")
    end

    {
      warning: { icon: "text-warning" },
      info:    { icon: "text-info"    },
      success: { icon: "text-success" }
    }.each do |severity, classes|
      it "returns the expected classes for #{severity.inspect}" do
        expect(helper.notification_bell_classes(severity)).to eq(classes)
      end
    end

    describe "variant: :dot — for the avatar notification indicator" do
      # Calibrated for WCAG 1.4.11 non-text-contrast 3:1 (graphics target),
      # NOT 1.4.6 text 7:1. The indicator dot is decorative; severity meaning
      # is also exposed in the user-menu Notifications row aria-live region.
      it "returns bg-danger-strong + pulse:true for :danger" do
        expect(helper.notification_bell_classes(:danger, variant: :dot))
          .to eq(bg: "bg-danger-strong", pulse: true)
      end

      it "returns bg-warning + pulse:false for :warning" do
        expect(helper.notification_bell_classes(:warning, variant: :dot))
          .to eq(bg: "bg-warning", pulse: false)
      end

      it "returns bg-info + pulse:false for :info" do
        expect(helper.notification_bell_classes(:info, variant: :dot))
          .to eq(bg: "bg-info", pulse: false)
      end

      it "falls back to :info classes for an unknown severity" do
        expect(helper.notification_bell_classes(:unknown, variant: :dot))
          .to eq(bg: "bg-info", pulse: false)
      end

      # Existing call sites pass severity without keyword arg; their behavior
      # must be unchanged (regression guard for the :icon variant default).
      it "defaults to :icon variant when variant kwarg is omitted" do
        expect(helper.notification_bell_classes(:danger))
          .to eq(icon: "text-danger dark:text-danger-strong")
      end
    end
  end

  describe "#canonical_severity" do
    it "returns the severity unchanged when it's canonical" do
      %i[danger warning info success].each do |sev|
        expect(helper.canonical_severity(sev)).to eq(sev)
      end
    end

    it "falls back to :info for off-canonical severities" do
      expect(helper.canonical_severity(:critical)).to eq(:info)
      expect(helper.canonical_severity(nil)).to eq(:info)
      expect(helper.canonical_severity(:made_up)).to eq(:info)
    end
  end

  describe "#avatar_button_aria_label" do
    it "returns the plain label when there are no unread notifications" do
      user = create(:user)

      expect(helper.avatar_button_aria_label(user)).to eq("User menu for #{user.full_name}")
    end

    it "includes count and severity phrase when unread > 0" do
      user = create(:user)
      PasswordChangedNotifier.with(record: user).deliver(user)

      label = helper.avatar_button_aria_label(user)

      expect(label).to include("1 unread notification,")
      expect(label).not_to include("1 unread notifications")
      expect(label).to include("a security alert")
    end

    it "uses the plural form when unread > 1" do
      user = create(:user)
      3.times do |i|
        PasswordChangedNotifier.with(record: user, idempotency_key: "k_#{i}").deliver(user)
      end

      label = helper.avatar_button_aria_label(user)

      expect(label).to include("3 unread notifications")
    end

    # The view partials and NotificationBroadcaster pass a computed summary,
    # which must not re-query the user's unread breakdown.
    it "accepts an explicit summary argument (skips the re-query)" do
      user = create(:user)
      precomputed = { count: 0, severity: nil }
      allow(user).to receive(:unread_notification_breakdown).and_call_original

      label = helper.avatar_button_aria_label(user, precomputed)

      expect(label).to eq("User menu for #{user.full_name}")
      expect(user).not_to have_received(:unread_notification_breakdown)
    end

    it "uses the explicit summary's severity phrase when unread > 0" do
      user = create(:user)
      precomputed = { count: 5, severity: :warning }
      allow(user).to receive(:unread_notification_breakdown).and_call_original

      label = helper.avatar_button_aria_label(user, precomputed)

      expect(label).to include("5 unread notifications")
      expect(label).to include("an important update")
      expect(user).not_to have_received(:unread_notification_breakdown)
    end
  end
end
