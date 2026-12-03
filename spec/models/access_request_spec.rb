require "rails_helper"

RSpec.describe AccessRequest do
  describe ".request!" do
    # A rival writes right after the uniqueness validation reads (its "Pluck"), so only the index refuses.
    def with_rival_request_after_validation(email_address)
      raced = false
      write_rival = lambda do |*, payload|
        next if raced || payload[:name] != "AccessRequest Pluck"

        raced = true
        described_class.insert_all!([ { email_address: email_address, created_at: Time.current, updated_at: Time.current } ])
      end

      ActiveSupport::Notifications.subscribed(write_rival, "sql.active_record") { yield }
    end

    it "stores the address normalized, with the note" do
      described_class.request!(" Pat@Example.COM ", note: "Hello")

      request = described_class.sole
      expect(request.email_address).to eq("pat@example.com")
      expect(request.note).to eq("Hello")
    end

    it "does nothing when a request already holds the address" do
      create(:access_request, email_address: "pat@example.com")

      expect { described_class.request!("PAT@example.com") }.not_to change(described_class, :count)
    end

    it "does nothing when a user already holds the address" do
      create(:user, email_address: "pat@example.com")

      expect { described_class.request!("Pat@example.com") }.not_to change(described_class, :count)
    end

    it "swallows an invalid address silently" do
      expect { described_class.request!("not-an-email") }.not_to change(described_class, :count)
    end

    it "swallows a lost uniqueness race" do
      with_rival_request_after_validation("pat@example.com") do
        expect { described_class.request!("pat@example.com") }.not_to raise_error
      end

      # The rival shares the save's savepoint, so no row at all proves the insert was refused.
      expect(described_class.count).to eq(0)
    end

    it "writes no ActivityLog" do
      expect { described_class.request!("pat@example.com") }.not_to change(ActivityLog, :count)
    end
  end

  describe "validations" do
    it "caps the note at 500 characters" do
      expect(build(:access_request, note: "a" * 501)).not_to be_valid
      expect(build(:access_request, note: "a" * 500)).to be_valid
    end
  end

  describe ".admitted?" do
    it "is true for an admitted address in any case or padding" do
      stub_access_requests
      described_class.request!(" Pat@Example.COM ")
      described_class.sole.admit!(by: create(:user))

      expect(described_class.admitted?("pat@example.com")).to be(true)
      expect(described_class.admitted?(" PAT@example.com ")).to be(true)
    end

    it "is false for a pending address" do
      stub_access_requests
      create(:access_request, email_address: "wait@example.com")

      expect(described_class.admitted?("wait@example.com")).to be(false)
    end

    it "is false for a declined address" do
      stub_access_requests
      create(:access_request, email_address: "no@example.com").decline!(by: create(:user))

      expect(described_class.admitted?("no@example.com")).to be(false)
    end

    it "is false for an unknown address" do
      stub_access_requests

      expect(described_class.admitted?("who@example.com")).to be(false)
    end

    it "is false once the setting is off" do
      stub_access_requests(enabled: false)
      create(:access_request, email_address: "pat@example.com").admit!(by: create(:user))

      expect(described_class.admitted?("pat@example.com")).to be(false)
    end
  end

  describe "#admit! and #decline!" do
    it "admit! stamps the time and the operator" do
      request = create(:access_request)
      operator = create(:user)

      expect(request.admit!(by: operator)).to be(true)

      expect(request.reload).to have_attributes(admitted_by: operator, declined_at: nil)
      expect(request.admitted_at).to be_present
    end

    it "a second admit! returns false and keeps the first admitted_at" do
      request = create(:access_request)
      operator = create(:user)
      request.admit!(by: operator)
      first = request.reload.admitted_at

      travel 1.hour do
        expect(request.admit!(by: operator)).to be(false)
      end
      expect(request.reload.admitted_at).to eq(first)
    end

    it "decline! stamps the time and returns false when already decided" do
      request = create(:access_request)
      operator = create(:user)

      expect(request.decline!(by: operator)).to be(true)
      expect(request.reload.declined_at).to be_present
      expect(request.decline!(by: operator)).to be(false)
      expect(request.admit!(by: operator)).to be(false)
    end

    it "writes exactly one admin-visible instance-level ActivityLog on admit!" do
      request = create(:access_request)
      operator = create(:user)

      expect { request.admit!(by: operator) }.to change(ActivityLog, :count).by(1)

      expect(ActivityLog.last).to have_attributes(
        action: "access_request.updated", visibility: "admin", workspace_id: nil
      )
    end

    it "writes none on creation" do
      expect { create(:access_request) }.not_to change(ActivityLog, :count)
    end

    it "nullifies admitted_by when the operator is deleted" do
      request = create(:access_request)
      operator = create(:user)
      request.admit!(by: operator)

      operator.destroy!

      expect(request.reload.admitted_by_id).to be_nil
    end
  end

  describe "scopes" do
    def one_request_of_each_state
      operator = create(:user)
      {
        pending: create(:access_request),
        digested: create(:access_request, digested_at: Time.current),
        admitted: create(:access_request).tap { |r| r.admit!(by: operator) },
        declined: create(:access_request).tap { |r| r.decline!(by: operator) },
        old: create(:access_request, created_at: 181.days.ago)
      }
    end

    it "pending excludes decided requests" do
      requests = one_request_of_each_state

      expect(described_class.pending).to contain_exactly(*requests.values_at(:pending, :digested, :old))
    end

    it "undigested also excludes digested requests" do
      requests = one_request_of_each_state

      expect(described_class.undigested).to contain_exactly(*requests.values_at(:pending, :old))
    end

    it "stale is older than 180 days" do
      requests = one_request_of_each_state

      expect(described_class.stale).to contain_exactly(requests[:old])
    end

    it "pending_first lists pending rows newest first, then decided rows newest first" do
      operator = create(:user)
      old_pending = create(:access_request, created_at: 2.days.ago)
      new_decided = create(:access_request, created_at: 1.minute.ago).tap { |r| r.admit!(by: operator) }
      old_decided = create(:access_request, created_at: 3.days.ago).tap { |r| r.decline!(by: operator) }
      new_pending = create(:access_request, created_at: 1.day.ago)

      expect(described_class.pending_first).to eq([ new_pending, old_pending, new_decided, old_decided ])
    end
  end

  describe "#decided?" do
    it "is false while pending" do
      expect(create(:access_request)).not_to be_decided
    end

    it "is true once admitted" do
      request = create(:access_request)

      request.admit!(by: create(:user))

      expect(request).to be_decided
    end

    it "is true once declined" do
      request = create(:access_request)

      request.decline!(by: create(:user))

      expect(request).to be_decided
    end
  end
end
