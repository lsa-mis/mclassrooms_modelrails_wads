require "rails_helper"

RSpec.describe WorkspaceInvitationExpiringSweepJob, type: :job do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  before do
    Noticed::Notification.delete_all
    Noticed::Event.delete_all
    clear_enqueued_jobs
  end

  # Expires inside the 24-hour window unless an attribute says otherwise.
  def invite(email, **attributes)
    create(:invitation, invitable: create(:workspace), invited_by: create(:user),
                        email: email, expires_at: 12.hours.from_now, **attributes)
  end

  def expiring_events
    Noticed::Event.where(type: "WorkspaceInvitationExpiringSoonNotifier")
  end

  describe "#perform" do
    it "dispatches WorkspaceInvitationExpiringSoonNotifier for invitations expiring within 24 hours" do
      invitation = invite(create(:user).email_address)

      expect {
        described_class.perform_now
      }.to change { expiring_events.count }.by(1)

      event = expiring_events.last
      expect(event.record_id).to eq invitation.id
      expect(event.record_type).to eq "Invitation"
    end

    it "does NOT dispatch for invitations expiring outside the 24-hour window" do
      invite(create(:user).email_address, expires_at: 5.days.from_now)

      expect {
        described_class.perform_now
      }.not_to change { expiring_events.count }
    end

    it "does NOT dispatch for already-accepted invitations" do
      invitee = create(:user)
      invite(invitee.email_address, status: "accepted", accepted_at: 1.hour.ago, accepted_by: invitee)

      expect {
        described_class.perform_now
      }.not_to change { expiring_events.count }
    end

    it "does NOT dispatch for already-declined invitations" do
      invite(create(:user).email_address, status: "declined", declined_at: 1.hour.ago)

      expect {
        described_class.perform_now
      }.not_to change { expiring_events.count }
    end

    it "skips magic-link invitations (email is nil)" do
      create(:invitation, :magic_link,
             invitable: create(:workspace),
             invited_by: create(:user),
             expires_at: 12.hours.from_now)

      expect {
        described_class.perform_now
      }.not_to change { expiring_events.count }
    end

    it "skips invitations whose email does not match a known User" do
      invite("ghost@example.com")

      expect {
        described_class.perform_now
      }.not_to change { expiring_events.count }
    end

    it "dispatches one Notifier per matching invitation when several are in the window" do
      workspace = create(:workspace)
      inviter = create(:user)
      [ 8.hours, 18.hours ].each do |remaining|
        create(:invitation, invitable: workspace, invited_by: inviter,
                            email: create(:user).email_address, expires_at: remaining.from_now)
      end

      expect {
        described_class.perform_now
      }.to change { expiring_events.count }.by(2)
    end

    it "does NOT dispatch for invitations that have already expired" do
      invite(create(:user).email_address, expires_at: 1.hour.ago)

      expect {
        described_class.perform_now
      }.not_to change { expiring_events.count }
    end

    it "skips a blocked invitation entirely — no in-app row, no email job (T13)" do
      invitee = create(:user)
      invitation = invite(invitee.email_address)
      create(:invitation_block, inviter: invitation.invited_by, email: invitee.email_address)

      expect { described_class.perform_now }
        .not_to change { expiring_events.count }
    end

    # The job and the Notifier's day-bucket idempotency key composed: a second
    # sweep in the same UTC day adds no event and no notification.
    it "deduplicates notifications when sweep runs twice within a day" do
      # Mid-day, so the +5h second sweep stays inside the same UTC day.
      anchor = Time.utc(2026, 5, 4, 8, 0, 0)
      travel_to(anchor)
      invitee = create(:user)
      invite(invitee.email_address, expires_at: anchor + 12.hours)

      described_class.perform_now
      travel_to(anchor + 5.hours)
      described_class.perform_now

      expect(expiring_events.count).to eq 1
      expect(
        Noticed::Notification.where(
          recipient: invitee,
          type: "WorkspaceInvitationExpiringSoonNotifier::Notification"
        ).count
      ).to eq 1
    end
  end
end
