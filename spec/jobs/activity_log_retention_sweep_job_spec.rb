# frozen_string_literal: true

require "rails_helper"

RSpec.describe ActivityLogRetentionSweepJob, type: :job do
  it "deletes activity older than the retention window" do
    stale = create(:activity_log, created_at: (described_class::RETENTION_WINDOW + 1.day).ago)

    described_class.perform_now

    expect(ActivityLog.exists?(stale.id)).to be(false)
  end

  it "keeps activity inside the window, right up to the boundary" do
    recent = create(:activity_log, created_at: 1.day.ago)
    near_boundary = create(:activity_log, created_at: (described_class::RETENTION_WINDOW - 1.day).ago)

    described_class.perform_now

    expect(ActivityLog.exists?(recent.id)).to be(true)
    expect(ActivityLog.exists?(near_boundary.id)).to be(true)
  end

  describe "security retention floor" do
    # Build `user` outside the warp, or it is stamped at the travelled-to time (#830).
    def personal_row(user, action, age)
      travel_to(age.ago) do
        create(:activity_log, :security, action: action, actor: user)
      end
    end

    def workspace_row(age)
      travel_to(age.ago) do
        ActivityLog.create!(action: "workspace.updated", trackable: create(:workspace))
      end
    end

    # The general window is shrunk so the floor decides the outcome: a band
    # between 365 days and 12 months can be zero days wide and never fail.
    it "keeps security rows older than the general window but younger than the floor" do
      stub_const("ActivityLogRetentionSweepJob::RETENTION_WINDOW", 30.days)
      kept = personal_row(create(:user), "user.password_changed", 60.days)
      swept = workspace_row(60.days)

      described_class.perform_now

      expect(ActivityLog.exists?(kept.id)).to be(true)
      expect(ActivityLog.exists?(swept.id)).to be(false)
    end

    # Across a Feb 29, 12.months.ago reaches further back than 365.days.ago; a
    # longer general window reproduces that inversion on any date.
    it "never deletes a security row the general window would keep" do
      stub_const("ActivityLogRetentionSweepJob::RETENTION_WINDOW", 400.days)
      security = personal_row(create(:user), "user.password_changed", 380.days)
      ordinary = workspace_row(380.days)

      described_class.perform_now

      expect(ActivityLog.exists?(ordinary.id)).to be(true) # the general window keeps it
      expect(ActivityLog.exists?(security.id)).to be(true) # so the floor must too
    end

    it "deletes security rows older than the floor" do
      doomed = personal_row(create(:user), "user.password_changed", 370.days)

      described_class.perform_now

      expect(ActivityLog.exists?(doomed.id)).to be(false)
    end

    it "still deletes non-security rows on the 12-month window" do
      doomed = workspace_row(13.months)

      described_class.perform_now

      expect(ActivityLog.exists?(doomed.id)).to be(false)
    end

    it "exempts by membership in ActivityLog::SECURITY_ACTIONS, not by visibility" do
      user = create(:user)
      admin_row = travel_to(13.months.ago) do
        ActivityLog.create!(action: "invitation.suppressed_delivery", trackable: user, visibility: "admin")
      end

      described_class.perform_now

      expect(ActivityLog.exists?(admin_row.id)).to be(false)
    end

    # Operatorship rows are written at admin visibility, so the floor has to key
    # off action membership, not the personal visibility the other members use.
    it "protects an operatorship row past the general window but inside the floor, whatever its visibility" do
      stub_const("ActivityLogRetentionSweepJob::RETENTION_WINDOW", 30.days)
      user = create(:user)
      travel_to(60.days.ago) { Operatorship.grant!(user: user, granted_by: create(:user)) }
      row = ActivityLog.find_by!(action: "operatorship.granted", trackable: user)

      described_class.perform_now

      expect(ActivityLog.exists?(row.id)).to be(true)
    end
  end

  it "runs on the low queue" do
    expect(described_class.queue_name).to eq("low")
  end
end
