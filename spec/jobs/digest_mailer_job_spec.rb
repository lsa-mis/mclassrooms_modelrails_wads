# frozen_string_literal: true

require "rails_helper"

RSpec.describe DigestMailerJob, type: :job do
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  before do
    Noticed::Notification.delete_all
    Noticed::Event.delete_all
    clear_enqueued_jobs
  end

  def due_daily_user
    user = user_with_utc_preferences
    set_email_frequency(user, "daily", digest_next_due_at: 1.minute.ago)
    user
  end

  # A fresh invitation per call: the same record twice in one minute dedupes into
  # one row, turning a two-item assertion into a one-item one.
  def deliver_one(user)
    before = user.notifications.pluck(:id)
    WorkspaceInvitationAcceptedNotifier
      .with(record: create(:invitation, invitable: create(:workspace),
                           email: user.email_address, invited_by: create(:user)))
      .deliver(user)
    user.notifications.where.not(id: before).sole
  end

  # Must match the schedule's queue, which silently wins (#1045).
  it "declares the queue config/recurring.yml actually routes it to" do
    expect(described_class.queue_name).to eq("mailers")
  end

  describe "#perform" do
    context "user is due for digest" do
      it "enqueues the digest mailer when there are unseen eligible notifications" do
        user = due_daily_user
        deliver_one(user)

        expect {
          described_class.perform_now
        }.to have_enqueued_mail(NotificationMailer, :digest)
      end

      # The dedupe between cycles is the watermark on the user's preferences;
      # the job marks nothing on the notification itself (D10).
      it "advances the cycle watermark after a successful enqueue" do
        user = due_daily_user
        deliver_one(user)
        expect(user.preferences.digest_last_sent_at).to be_nil

        # travel, not freeze_time: the window is half-open, so a row created in
        # the cycle start's own second is deferred to the next cycle.
        travel 1.minute do
          described_class.perform_now

          expect(user.preferences.reload.digest_last_sent_at)
            .to be_within(1.second).of(Time.current)
        end
      end

      it "skips the user entirely when DND is on (no mail, watermark untouched, but bumps next_due)" do
        user = due_daily_user
        deliver_one(user)
        prefs = user.preferences.notification_preferences
        user.preferences.update!(notification_preferences: prefs.merge("quiet_hours" => { "enabled" => true, "start" => "00:00", "end" => "23:59", "allow_urgent" => true }))
        previous_due = user.preferences.digest_next_due_at

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)

        expect(user.preferences.reload.digest_last_sent_at).to be_nil
        expect(user.preferences.reload.digest_next_due_at).to be > previous_due
      end

      it "skips when digest is disabled in preferences (frequency back to instant)" do
        user = due_daily_user
        deliver_one(user)
        set_email_frequency(user, "instant")

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)
      end

      it "skips empty windows but still bumps digest_next_due_at" do
        user = due_daily_user
        previous_due = user.preferences.digest_next_due_at
        previous_sent = user.preferences.digest_last_sent_at

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)

        user.preferences.reload
        expect(user.preferences.digest_next_due_at).to be > Time.current
        expect(user.preferences.digest_next_due_at).not_to eq(previous_due)
        expect(user.preferences.digest_last_sent_at).to eq(previous_sent)
      end

      # Cycle dedupe is the watermark: anything created at or before the last
      # cycle's start has already had its chance to be digested.
      it "excludes notifications older than the cycle watermark" do
        user = due_daily_user
        deliver_one(user)
        user.preferences.update!(digest_last_sent_at: 1.minute.from_now)

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)
      end

      it "excludes non-digest-eligible categories (security stays out of digest)" do
        user = due_daily_user
        # PasswordChangedNotifier is :security category — never digestable.
        PasswordChangedNotifier.with(record: user).deliver(user)

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)
      end

      it "bumps digest_last_sent_at when a digest is enqueued" do
        user = due_daily_user
        deliver_one(user)
        previous_sent = user.preferences.digest_last_sent_at

        described_class.perform_now

        expect(user.preferences.reload.digest_last_sent_at).not_to eq(previous_sent)
        expect(user.preferences.digest_last_sent_at).to be_within(5.seconds).of(Time.current)
      end
    end

    # Suspended users are skipped in the candidate scope, at no cost (#1132).
    context "user is suspended" do
      it "enqueues no digest and leaves the cycle watermark alone" do
        user = due_daily_user
        deliver_one(user)
        user.update!(suspended_at: Time.current)
        previous_due = user.preferences.digest_next_due_at

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)

        expect(user.preferences.reload.digest_next_due_at).to eq(previous_due),
          "a suspended user was still processed by the digest cycle"
      end

      it "still enqueues for an active user in the same cycle" do
        user = due_daily_user
        deliver_one(user)

        expect {
          described_class.perform_now
        }.to have_enqueued_mail(NotificationMailer, :digest)
      end
    end

    context "user is NOT due for digest" do
      it "skips the user entirely (no mail, timestamps unchanged)" do
        user = user_with_utc_preferences
        user.preferences.update!(digest_next_due_at: 1.day.from_now)
        previous_due = user.preferences.digest_next_due_at

        expect {
          described_class.perform_now
        }.not_to have_enqueued_mail(NotificationMailer, :digest)

        expect(user.preferences.reload.digest_next_due_at).to eq(previous_due)
      end
    end

    context "uses a single indexed range scan, not per-user polling" do
      # One scan for the candidate set, pinned by comparing two population sizes.

      # SELECTs only: the job writes each visited user's preferences by design (#1048).
      it "does not add a user_preferences SELECT per additional due user" do
        user = user_with_utc_preferences
        user.preferences.update!(digest_next_due_at: 1.minute.ago)

        one_due = count_selects_touching("user_preferences") { described_class.perform_now }
        2.times { user_with_utc_preferences }
        UserPreferences.update_all(digest_next_due_at: 1.minute.ago)
        three_due = count_selects_touching("user_preferences") { described_class.perform_now }

        expect(three_due).to eq(one_due),
          "one due user costs #{one_due} user_preferences SELECT(s) and three cost " \
          "#{three_due} — the candidate scan is joining the table but not preloading it, " \
          "so each user re-queries their own row"
      end
    end
  end

  # D10: the digest keys off READ state, not a "seen" stamp the job wrote to
  # itself, and its cycle watermark is half-open so nothing falls in the gap.
  describe "digest correctness (D10)" do
    it "excludes notifications the recipient has already read" do
      user = due_daily_user
      deliver_one(user).update!(read_at: Time.current)

      expect { described_class.perform_now }
        .not_to have_enqueued_mail(NotificationMailer, :digest)
    end

    # The window is [floor, cycle_started_at): stamping the time after delivery
    # would swallow rows that arrive while the mail is being built.
    it "carries a row that arrives mid-cycle into the next digest instead of dropping it" do
      user = due_daily_user
      deliver_one(user)
      allow(NotificationMailer).to receive(:digest).and_wrap_original do |orig, *args|
        travel 1.minute
        deliver_one(user)
        orig.call(*args)
      end
      described_class.perform_now
      clear_enqueued_jobs
      allow(NotificationMailer).to receive(:digest).and_call_original
      user.preferences.update!(digest_next_due_at: 1.minute.ago)

      expect { described_class.perform_now }
        .to have_enqueued_mail(NotificationMailer, :digest)
    end

    # Ids, not records: a GlobalID for a row retention has deleted raises
    # DeserializationError and dead-letters the whole digest.
    it "still delivers when a selected row is deleted before the mail renders" do
      user = due_daily_user
      kept = deliver_one(user)
      doomed = deliver_one(user)
      described_class.perform_now
      doomed.destroy!

      expect { perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) }.not_to raise_error

      expect(ActionMailer::Base.deliveries.last.to).to eq([ user.email_address ])
      expect(user.notifications.where(id: kept.id)).to exist
    end
  end

  # D10: the mailer is the last gate — it re-queries at render time, because a
  # user can read an item between the job selecting it and the mail going out.
  describe "delivery-time re-check" do
    it "renders only the ids still unread at delivery" do
      user = user_with_utc_preferences
      unread = deliver_one(user)
      read_since = deliver_one(user)
      read_since.update!(read_at: Time.current)

      mail = NotificationMailer.digest(user, [ unread.id, read_since.id ])

      # Both ids were selected; only the still-unread one survives the
      # delivery-time re-query, so the digest describes one item, not two.
      expect(mail.to).to eq([ user.email_address ])
      expect(mail.body.encoded)
        .to include(I18n.t("notification_mailer.digest.preheader", count: 1))
    end

    it "sends nothing when every selected id has been read since" do
      user = user_with_utc_preferences
      read_since = deliver_one(user)
      read_since.update!(read_at: Time.current)

      mail = NotificationMailer.digest(user, [ read_since.id ])

      expect(mail.message).to be_a(ActionMailer::Base::NullMail)
    end
  end
end
