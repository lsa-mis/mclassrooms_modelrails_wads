# frozen_string_literal: true

require "rails_helper"

RSpec.describe NotificationCleanupJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  before do
    Noticed::Notification.delete_all
    Noticed::Event.delete_all
  end

  # `recipient` is built by the caller, outside the warp.
  def deliver_workspace_invitation_at(time, recipient:)
    travel_to(time) do
      invitation = create(:invitation, invitable: create(:workspace),
                          email: recipient.email_address, invited_by: create(:user))
      WorkspaceInvitationAcceptedNotifier.with(record: invitation).deliver(recipient)
    end
    recipient.notifications.last
  end

  def deliver_read_invitation(age, recipient:)
    deliver_workspace_invitation_at(age.ago, recipient: recipient).tap do |notification|
      notification.update!(read_at: age.ago)
    end
  end

  def user_retaining(days)
    create(:user).tap do |user|
      user.create_preferences!
      prefs = user.preferences.notification_preferences
      user.preferences.update!(notification_preferences: prefs.merge("retention_days" => days))
    end
  end

  describe "#perform" do
    context "user with retention_days = 90" do
      it "deletes read notifications older than the (days + 2) grace period" do
        old = deliver_read_invitation(100.days, recipient: user_retaining(90))

        expect {
          described_class.perform_now
        }.to change { Noticed::Notification.where(id: old.id).count }.from(1).to(0)
      end

      it "keeps read notifications inside the 2-day grace window (91 days old)" do
        in_grace = deliver_read_invitation(91.days, recipient: user_retaining(90))

        described_class.perform_now

        expect(Noticed::Notification.where(id: in_grace.id)).to exist
      end

      it "keeps read notifications under the retention threshold (60 days old)" do
        recent = deliver_read_invitation(60.days, recipient: user_retaining(90))

        described_class.perform_now

        expect(Noticed::Notification.where(id: recent.id)).to exist
      end

      it "never deletes unread notifications regardless of age" do
        ancient_unread = deliver_workspace_invitation_at(2.years.ago, recipient: user_retaining(90))

        described_class.perform_now

        expect(Noticed::Notification.where(id: ancient_unread.id)).to exist
      end
    end

    context "user without preferences row" do
      it "sweeps at the default retention, matching what the index hint tells them" do
        unconfigured = create(:user)
        old = deliver_read_invitation(100.days, recipient: unconfigured)
        recent = deliver_read_invitation(50.days, recipient: unconfigured)

        described_class.perform_now

        expect(Noticed::Notification.where(id: old.id)).not_to exist
        expect(Noticed::Notification.where(id: recent.id)).to exist
      end
    end

    context "scoping per-user" do
      it "doesn't delete other users' notifications even when their retention says delete" do
        short_retention = user_retaining(30)
        default_retention = create(:user)
        default_retention.create_preferences!  # default 90-day retention
        old_for_user = deliver_read_invitation(40.days, recipient: short_retention)
        recent_for_other = deliver_read_invitation(40.days, recipient: default_retention)

        described_class.perform_now

        expect(Noticed::Notification.where(id: old_for_user.id)).not_to exist
        expect(Noticed::Notification.where(id: recent_for_other.id)).to exist
      end
    end

    context "fault isolation" do
      # A string retention_days raises TypeError in that user's body alone: a
      # real data fault, so the rescue runs for the reason it exists.
      def corrupt_retention_for(someone)
        someone.create_preferences! unless someone.preferences
        prefs = someone.preferences.notification_preferences
        someone.preferences.update_column(:notification_preferences, prefs.merge("retention_days" => "90"))
      end

      it "reports one user's failure and still sweeps the next user" do
        broken = create(:user)
        corrupt_retention_for(broken)
        healthy = create(:user)
        healthy.create_preferences!
        old_for_healthy = deliver_read_invitation(100.days, recipient: healthy)
        allow(Rails.error).to receive(:report)

        described_class.perform_now

        expect(Rails.error).to have_received(:report).with(
          instance_of(TypeError),
          hash_including(handled: true, context: hash_including(user_id: broken.id))
        ).once
        expect(Noticed::Notification.where(id: old_for_healthy.id)).not_to exist
      end

      # A partial failure raises nothing, so the job must log it (#944).
      it "says how much of the sweep succeeded when only some users failed" do
        2.times { corrupt_retention_for(create(:user)) }
        create(:user).create_preferences!
        allow(Rails.error).to receive(:report)
        allow(Rails.logger).to receive(:warn)

        described_class.perform_now

        expect(Rails.logger).to have_received(:warn).with(/swept 1 of 3 users \(2 failed; last: TypeError\)/).once
      end

      it "re-raises when every attempted user failed, so the queue records a failure" do
        2.times { corrupt_retention_for(create(:user)) }
        allow(Rails.error).to receive(:report)

        expect { described_class.perform_now }.to raise_error(TypeError)
      end
    end

    context "user whose stored retention is an explicit null (a pre-migration Never choice)" do
      it "sweeps at the Never cap, not never" do
        user = create(:user)
        user.create_preferences!
        prefs = user.preferences.notification_preferences
        user.preferences.update_column(:notification_preferences, prefs.merge("retention_days" => nil))
        ancient = deliver_read_invitation(400.days, recipient: user)
        within_cap = deliver_read_invitation(200.days, recipient: user)

        described_class.perform_now

        expect(Noticed::Notification.where(id: ancient.id)).not_to exist
        expect(Noticed::Notification.where(id: within_cap.id)).to exist
      end
    end

    describe "preferences loading" do
      # Two population sizes, not a fixed budget: both fit one find_each batch,
      # so a preloaded sweep costs the same at either (#1048).
      def user_preferences_queries_after_adding(users)
        create_list(:user, users).each(&:create_preferences!)
        count_queries_touching("user_preferences") { described_class.perform_now }
      end

      it "does not issue more user_preferences queries as the population grows 10x" do
        small = user_preferences_queries_after_adding(5)
        large = user_preferences_queries_after_adding(50)

        # A count of zero would satisfy the equality without proving anything.
        expect(small).to be_positive
        expect(large).to eq(small)
      end
    end
  end

  it "runs on the low queue" do
    expect(described_class.queue_name).to eq("low")
  end

  # Childless-only, never age-based: deleting an event cascades to its rows (#811).
  describe "orphan event pruning" do
    def event_with_notification(recipient, read_at: nil, created_at: Time.current)
      event = Noticed::Event.create!(type: "PasswordChangedNotifier", params: {},
                                     record: recipient, created_at: created_at)
      Noticed::Notification.create!(
        event: event, recipient: recipient, type: "PasswordChangedNotifier::Notification",
        read_at: read_at, created_at: created_at
      )
      event
    end

    it "keeps an event that still has a notification, however old" do
      event = event_with_notification(create(:user), created_at: 5.years.ago)

      described_class.perform_now

      expect(Noticed::Event.exists?(event.id)).to be(true),
        "age is not a pruning criterion — this event still belongs to somebody's list"
    end

    it "prunes an event whose last notification this run deleted" do
      recipient = create(:user)
      recipient.create_preferences!(timezone: "UTC")
      event = event_with_notification(recipient, read_at: 1.year.ago, created_at: 1.year.ago)

      described_class.perform_now

      expect(Noticed::Notification.exists?(event_id: event.id)).to be(false)
      expect(Noticed::Event.exists?(event.id)).to be(false),
        "the sweep emptied this event and then left the ledger row behind"
    end

    it "prunes a childless event that is one second old" do
      event = Noticed::Event.create!(type: "PasswordChangedNotifier", params: {},
                                     record: create(:user), created_at: 1.second.ago)

      described_class.perform_now

      expect(Noticed::Event.exists?(event.id)).to be(false),
        "childless is the whole criterion; waiting for an orphan to age proves nothing " \
        "and only delays the delete"
    end

    it "asks the notifications table, not the counter cache" do
      sql = described_class.orphan_events.to_sql

      expect(sql).not_to include("notifications_count"),
        "noticed_events.notifications_count was deliberately left stale, so pruning on it " \
        "would delete events that still have rows"
      expect(sql).to include("noticed_notifications")
    end
  end
end
