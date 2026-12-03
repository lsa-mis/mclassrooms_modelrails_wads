# frozen_string_literal: true

require "rails_helper"

# Panel-flagged hardening cases: idempotency under retry, atomicity of
# mid-fan-out failures, deleted records mid-flight, throttle fail-open,
# and concurrent mark-all-read + arrival. Each describe block isolates
# one error contract.
RSpec.describe "Notifications hardening", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  before do
    Noticed::Notification.delete_all
    Noticed::Event.delete_all
  end

  describe "idempotent event insertion under retry" do
    def resent_invitation_for(user)
      create(:invitation, invitable: create(:workspace), email: user.email_address, invited_by: create(:user))
    end

    it "creates exactly one event when the same Notifier fires twice in the same minute" do
      user = create(:user)
      invitation = resent_invitation_for(user)

      freeze_time do
        WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)

        expect {
          WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)
        }.not_to change(Noticed::Event, :count)
      end
    end

    it "swallows RecordNotUnique silently — no exception escapes" do
      user = create(:user)
      invitation = resent_invitation_for(user)

      freeze_time do
        WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)

        expect {
          WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)
        }.not_to raise_error
      end
    end

    it "returns :deduplicated sentinel on the duplicate dispatch" do
      user = create(:user)
      invitation = resent_invitation_for(user)

      freeze_time do
        first = WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)
        second = WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)

        expect(first).to eq(:delivered)
        expect(second).to eq(:deduplicated)
      end
    end
  end

  describe "fan-out atomicity (Event saves with all-or-nothing notifications)" do
    it "rolls back the Event row when notifications.insert_all! raises" do
      user = create(:user)
      insert_failed = false
      failing_insert = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
        next unless payload[:sql].include?('INSERT INTO "noticed_notifications"')

        insert_failed = true
        raise ActiveRecord::StatementInvalid, "forced notification insert failure"
      end

      begin
        expect {
          PasswordChangedNotifier.with(record: user).deliver(user) rescue nil
        }.not_to change { [ Noticed::Event.count, Noticed::Notification.count ] }
      ensure
        ActiveSupport::Notifications.unsubscribe(failing_insert)
      end

      expect(insert_failed).to be(true)
    end
  end

  describe "recipient deleted before digest job runs" do
    it "skips orphaned notifications without raising" do
      user = create(:user)
      invitation = create(:invitation, invitable: create(:workspace),
                          email: user.email_address, invited_by: create(:user))
      WorkspaceInvitationAcceptedNotifier.with(record: invitation).deliver(user)

      user.destroy  # cascades notifications via the User#dependent: :delete_all

      expect { DigestMailerJob.perform_now }.not_to raise_error
    end
  end

  describe "notifiable deleted during render" do
    it "render_safe_or_placeholder swallows RecordNotFound and renders the placeholder" do
      user = create(:user)
      invitation = create(:invitation, invitable: create(:workspace),
                          email: user.email_address, invited_by: create(:user))
      WorkspaceInvitationResentNotifier.with(record: invitation).deliver(user)
      notification = user.notifications.first

      invitation.destroy  # tombstones the polymorphic record

      result = notification.render_safe_or_placeholder do
        notification.message
      end

      expect(result).to eq(I18n.t("notifications.placeholder"))
    end
  end

  describe "throttle fail-open under cache miss" do
    it "still enqueues the security mailer when Rails.cache.increment returns nil" do
      user = create(:user)
      allow(Rails.cache).to receive(:increment).and_return(nil)

      expect {
        PasswordChangedNotifier.with(record: user).deliver(user)
      }.to change(Noticed::Event, :count).by(1)
    end
  end

  describe "concurrent mark_all_read with mid-batch arrival" do
    # Deterministic mid-batch arrival: drive the existing controller flow
    # (which uses an atomic update_all, not in_batches) and assert that a
    # notification arriving AFTER the mark_all_read commit stays unread.
    # If the controller ever switches to in_batches with a non-snapshot
    # WHERE clause, this test catches the silent loss of late arrivals.
    it "doesn't lose notifications that arrive after mark_all_read commits" do
      user = create(:user)
      invited_by = create(:user)
      workspace = create(:workspace)
      sign_in(user)
      # Sign-in dispatches a SignInFromNewDeviceNotifier; clear so the count
      # math below isn't off-by-one.
      user.notifications.destroy_all
      3.times do |i|
        travel_to(Time.current + (i + 1).minutes) do
          WorkspaceInvitationAcceptedNotifier
            .with(record: create(:invitation, invitable: workspace,
                                 email: "x#{i}#{SecureRandom.hex(2)}@example.com",
                                 invited_by: invited_by))
            .deliver(user)
        end
      end
      expect(user.notifications.where(read_at: nil).count).to eq(3)

      post settings_notification_readings_path

      expect(user.notifications.where(read_at: nil).count).to eq(0)

      # New arrival AFTER mark_all_read committed must stay unread.
      travel_to(Time.current + 10.minutes) do
        WorkspaceInvitationAcceptedNotifier
          .with(record: create(:invitation, invitable: workspace,
                               email: "late@example.com",
                               invited_by: invited_by))
          .deliver(user)
      end

      expect(user.notifications.where(read_at: nil).count).to eq(1)
      expect(user.notifications.where.not(read_at: nil).count).to eq(3)
    end
  end
end
