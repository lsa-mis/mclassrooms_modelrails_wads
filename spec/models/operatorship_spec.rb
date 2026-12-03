require "rails_helper"

RSpec.describe Operatorship do
  describe ".grant!" do
    it "creates a kept operatorship and a STRICT admin-tier audit row in one transaction" do
      user = create(:user)
      granter = create(:user)

      expect {
        described_class.grant!(user: user, granted_by: granter)
      }.to change(described_class.kept, :count).by(1)
        .and change(ActivityLog, :count).by(1)

      row = ActivityLog.order(:id).last
      expect(row.action).to eq("operatorship.granted")
      expect(row.actor).to eq(granter)
      expect(row.trackable).to eq(user)
      expect(row.workspace_id).to be_nil
      expect(row.visibility).to eq("admin")
    end

    it "rolls back the operatorship when the audit row cannot be written" do
      user = create(:user)
      granter = create(:user)
      allow(ActivityLog).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { described_class.grant!(user: user, granted_by: granter) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(described_class.count).to eq(0)
    end

    it "refuses a second kept operatorship for the same user at the database" do
      user = create(:user)
      described_class.grant!(user: user)

      expect { described_class.grant!(user: user) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "allows a new grant after a revoke" do
      user = create(:user)
      described_class.grant!(user: user).revoke!

      expect { described_class.grant!(user: user) }.to change(described_class.kept, :count).by(1)
    end
  end

  describe "#revoke!" do
    it "discards the row and writes the revoked audit row with the revoker as actor" do
      operatorship = described_class.grant!(user: create(:user))
      granter = create(:user)

      expect { operatorship.revoke!(revoked_by: granter) }.to change(ActivityLog, :count).by(1)

      expect(operatorship.reload).to be_discarded
      row = ActivityLog.order(:id).last
      expect(row.action).to eq("operatorship.revoked")
      expect(row.actor).to eq(granter)
      expect(row.visibility).to eq("admin")
    end

    it "rolls back the discard when the audit row cannot be written" do
      operatorship = described_class.grant!(user: create(:user))
      granter = create(:user)
      allow(ActivityLog).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { operatorship.revoke!(revoked_by: granter) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(operatorship.reload).to be_kept
    end

    it "is idempotent: a second revoke! writes no audit row and leaves discarded_at unchanged" do
      operatorship = described_class.grant!(user: create(:user))
      granter = create(:user)
      operatorship.revoke!(revoked_by: granter)
      discarded_at = operatorship.reload.discarded_at

      result = nil
      expect {
        result = operatorship.revoke!(revoked_by: granter)
      }.not_to change(ActivityLog, :count)

      expect(operatorship.reload.discarded_at).to eq(discarded_at)
      expect(result).to be(false)
    end
  end

  it "keeps both audit actions behind the security retention floor" do
    expect(ActivityLog::SECURITY_ACTIONS).to include("operatorship.granted", "operatorship.revoked")
  end

  describe "#revoke_by_operator!" do
    it "revokes and reports :revoked when another kept operatorship remains" do
      operatorship = described_class.grant!(user: create(:user))
      described_class.grant!(user: create(:user))
      granter = create(:user)

      result = operatorship.revoke_by_operator!(granter)

      expect(result).to be(:revoked)
      expect(operatorship.reload).to be_discarded
    end

    it "refuses and reports :last_operator for the last kept operatorship, writing no audit row" do
      operatorship = described_class.grant!(user: create(:user))
      granter = create(:user)

      result = nil
      expect {
        result = operatorship.revoke_by_operator!(granter)
      }.not_to change(ActivityLog, :count)

      expect(result).to be(:last_operator)
      expect(operatorship.reload).to be_kept
    end

    it "reports :already_revoked without writing a second audit row for a discarded operatorship" do
      operatorship = described_class.grant!(user: create(:user))
      described_class.grant!(user: create(:user))
      granter = create(:user)
      operatorship.revoke!(revoked_by: granter)
      discarded_at = operatorship.reload.discarded_at

      result = nil
      expect {
        result = operatorship.revoke_by_operator!(granter)
      }.not_to change(ActivityLog, :count)

      expect(result).to be(:already_revoked)
      expect(operatorship.reload.discarded_at).to eq(discarded_at)
    end

    it "refuses and reports :self_revoke when the revoker is the operatorship's own user, writing no audit row" do
      user = create(:user)
      operatorship = described_class.grant!(user: user)
      described_class.grant!(user: create(:user))

      result = nil
      expect {
        result = operatorship.revoke_by_operator!(user)
      }.not_to change(ActivityLog, :count)

      expect(result).to be(:self_revoke)
      expect(operatorship.reload).to be_kept
    end

    # Sequential stand-in for two concurrent revokes: SQLite's writer lock serializes
    # any real race into one of these two orders. See /docs/developer/architecture.
    it "never lets kept operators reach zero, revoking the first row before the second" do
      first = described_class.grant!(user: create(:user))
      second = described_class.grant!(user: create(:user))
      granter = create(:user)

      first_result = first.revoke_by_operator!(granter)
      second_result = second.revoke_by_operator!(granter)

      expect(first_result).to be(:revoked)
      expect(second_result).to be(:last_operator)
      expect(described_class.kept.count).to eq(1)
    end

    it "never lets kept operators reach zero, revoking the second row before the first" do
      first = described_class.grant!(user: create(:user))
      second = described_class.grant!(user: create(:user))
      granter = create(:user)

      second_result = second.revoke_by_operator!(granter)
      first_result = first.revoke_by_operator!(granter)

      expect(second_result).to be(:revoked)
      expect(first_result).to be(:last_operator)
      expect(described_class.kept.count).to eq(1)
    end
  end
end
