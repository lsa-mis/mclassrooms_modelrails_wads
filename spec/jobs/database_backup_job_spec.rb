require "rails_helper"

RSpec.describe DatabaseBackupJob, type: :job do
  def folder(caveat: nil)
    instance_double(DatabaseBackup::Folder, caveat: caveat)
  end

  def stub_backup_to(destination)
    backup = instance_double(DatabaseBackup, take!: "backups/production/key.tar.gz")
    allow(DatabaseBackup).to receive(:destination).and_return(destination)
    allow(DatabaseBackup).to receive(:new).with(destination: destination).and_return(backup)
    backup
  end

  it "takes a backup to the configured destination" do
    backup = stub_backup_to(folder)

    described_class.perform_now

    expect(backup).to have_received(:take!)
  end

  it "warns when the destination can't survive losing the server's disk" do
    stub_backup_to(folder(caveat: "same disk as the database"))
    allow(Rails.logger).to receive(:warn)

    described_class.perform_now

    expect(Rails.logger).to have_received(:warn).with(/same disk as the database/)
  end

  it "warns and takes nothing when backups are off" do
    allow(DatabaseBackup).to receive(:destination).and_return(nil)
    allow(DatabaseBackup).to receive(:new)
    allow(Rails.logger).to receive(:warn)

    described_class.perform_now

    expect(DatabaseBackup).not_to have_received(:new)
    expect(Rails.logger).to have_received(:warn).with(/Backups are off/)
  end

  it "runs on the default queue" do
    expect(described_class.queue_name).to eq("default")
  end
end
