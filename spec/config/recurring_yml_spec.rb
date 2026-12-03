# frozen_string_literal: true

require "rails_helper"

RSpec.describe "config/recurring.yml", type: :config do
  def production_entry(name)
    ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).fetch("production").fetch(name)
  end

  it "schedules WorkspaceInvitationExpiringSweepJob every 6 hours" do
    entry = production_entry("workspace_invitation_expiring_sweep")

    expect(entry["class"]).to eq("WorkspaceInvitationExpiringSweepJob")
    expect(entry["queue"]).to eq("default")
    expect(entry["schedule"]).to match(/every 6 hours/i)
  end

  it "schedules WorkspaceCapacitySweepJob every 12 hours" do
    entry = production_entry("workspace_capacity_sweep")

    expect(entry["class"]).to eq("WorkspaceCapacitySweepJob")
    expect(entry["queue"]).to eq("default")
    expect(entry["schedule"]).to match(/every 12 hours/i)
  end

  it "backs up every day by default, on a schedule Solid Queue can read" do
    entry = production_entry("database_backup")

    expect(entry["class"]).to eq("DatabaseBackupJob")
    expect(entry["queue"]).to eq("default")
    expect(entry["schedule"]).to eq("every day at 2am")
    expect(Fugit.parse(entry["schedule"])).to be_a(Fugit::Cron)
  end

  it "takes the backup schedule from BACKUP_SCHEDULE when it is set" do
    original = ENV["BACKUP_SCHEDULE"]
    ENV["BACKUP_SCHEDULE"] = "every hour"

    entry = production_entry("database_backup")

    expect(entry["schedule"]).to eq("every hour")
  ensure
    ENV["BACKUP_SCHEDULE"] = original
  end

  it "preserves the existing solid-queue clear-finished-jobs schedule" do
    entry = production_entry("clear_solid_queue_finished_jobs")

    expect(entry["command"]).to include("SolidQueue::Job.clear_finished_in_batches")
  end

  it "sends the access-request digest daily at 9am by default, on the mailers queue" do
    entry = production_entry("access_request_digest")

    expect(entry["class"]).to eq("AccessRequestDigestJob")
    expect(entry["queue"]).to eq("mailers")
    expect(entry["schedule"]).to eq("every day at 9am")
    expect(Fugit.parse(entry["schedule"])).to be_a(Fugit::Cron)
  end

  it "takes the digest schedule from ACCESS_REQUEST_DIGEST_SCHEDULE when it is set" do
    original = ENV["ACCESS_REQUEST_DIGEST_SCHEDULE"]
    ENV["ACCESS_REQUEST_DIGEST_SCHEDULE"] = "every day at 6pm"

    entry = production_entry("access_request_digest")

    expect(entry["schedule"]).to eq("every day at 6pm")
  ensure
    ENV["ACCESS_REQUEST_DIGEST_SCHEDULE"] = original
  end

  it "sweeps stale access requests daily at 3am on the low queue" do
    entry = production_entry("access_request_sweep")

    expect(entry["class"]).to eq("AccessRequestSweepJob")
    expect(entry["queue"]).to eq("low")
    expect(entry["schedule"]).to eq("every day at 3am")
  end
end
