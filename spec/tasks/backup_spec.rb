require "rails_helper"
require "rake"

RSpec.describe "backup rake tasks" do
  before(:all) { RakeTasks.load_once }

  def configure_backups(caveat: nil, **results)
    destination = instance_double(DatabaseBackup::Folder, caveat: caveat)
    backup = instance_double(DatabaseBackup, **results)
    allow(DatabaseBackup).to receive(:destination).and_return(destination)
    allow(DatabaseBackup).to receive(:new).with(destination: destination).and_return(backup)
    backup
  end

  def configure_backups_off
    allow(DatabaseBackup).to receive(:destination).and_return(nil)
  end

  it "backup:now takes a backup and names it" do
    configure_backups(take!: "backups/production/2026-11-01T140005Z.tar.gz")

    expect { RakeTasks.invoke("backup:now") }.to output(/backups\/production\/2026-11-01T140005Z\.tar\.gz/).to_stdout
  end

  it "backup:now stops with the fix when backups are off" do
    configure_backups_off

    expect { RakeTasks.invoke("backup:now") }.to raise_error(SystemExit).and output(/Backups are off/).to_stderr
  end

  it "backup:status names the latest backup" do
    configure_backups(latest: "backups/production/2026-11-01T140005Z.tar.gz")

    expect { RakeTasks.invoke("backup:status") }.to output(/Latest: backups\/production\/2026-11-01T140005Z/).to_stdout
  end

  it "backup:status says so when there is none yet" do
    configure_backups(latest: nil)

    expect { RakeTasks.invoke("backup:status") }.to output(/No backup yet/).to_stdout
  end

  it "backup:status says when backups are off" do
    configure_backups_off

    expect { RakeTasks.invoke("backup:status") }.to output(/Backups are off/).to_stdout
  end

  it "backup:status passes on the destination's caveat" do
    configure_backups(caveat: "same disk as the database", latest: "backups/production/2026-11-01T140005Z.tar.gz")

    expect { RakeTasks.invoke("backup:status") }.to output(/same disk as the database/).to_stdout
  end

  it "backup:restore with no key restores the latest and says where the old file went" do
    backup = configure_backups(restore!: Pathname("storage/production.sqlite3.before-restore"))

    expect { RakeTasks.invoke("backup:restore") }.to output(/before-restore/).to_stdout

    expect(backup).to have_received(:restore!).with(nil)
  end

  it "backup:restore restores the backup it is given" do
    backup = configure_backups(restore!: Pathname("storage/production.sqlite3.before-restore"))

    expect { RakeTasks.invoke("backup:restore", "backups/production/old.tar.gz") }.to output(/before-restore/).to_stdout

    expect(backup).to have_received(:restore!).with("backups/production/old.tar.gz")
  end
end
