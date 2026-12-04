# frozen_string_literal: true

require "rails_helper"

RSpec.describe DatabaseBackup::Folder do
  def in_temporary_root
    Dir.mktmpdir { |path| yield Pathname.new(path) }
  end

  it "stores each key at that path under the folder, so the backups can be browsed and copied by hand" do
    in_temporary_root do |root|
      folder = described_class.new(root)

      folder.upload("backups/production/2026-11-01T140005Z.tar.gz", StringIO.new("snapshot"))

      expect(root.join("backups/production/2026-11-01T140005Z.tar.gz").read).to eq("snapshot")
    end
  end

  it "downloads what it stored, whole" do
    in_temporary_root do |root|
      folder = described_class.new(root)
      folder.upload("backups/production/latest", StringIO.new("pointer"))

      downloaded = folder.download("backups/production/latest")

      expect(downloaded).to eq("pointer")
    end
  end

  it "downloads what it stored in chunks" do
    in_temporary_root do |root|
      folder = described_class.new(root)
      folder.upload("backups/production/latest", StringIO.new("pointer"))
      chunks = []

      folder.download("backups/production/latest") { |chunk| chunks << chunk }

      expect(chunks.join).to eq("pointer")
    end
  end

  it "raises the same not-found error a bucket does" do
    in_temporary_root do |root|
      folder = described_class.new(root)

      expect { folder.download("backups/production/latest") }.to raise_error(ActiveStorage::FileNotFoundError)
    end
  end

  it "prunes backups older than its retention, keeping the one just taken" do
    in_temporary_root do |root|
      folder = described_class.new(root, retention: 30.days)
      names = %w[2026-09-01T000000Z 2026-10-15T000000Z 2026-11-01T140005Z].map { |time| "backups/production/#{time}.tar.gz" }
      names.each { |key| folder.upload(key, StringIO.new("x")) }

      travel_to Time.utc(2026, 11, 1, 15) do
        folder.prune("backups/production", keep: names.last)
      end

      expect(names.map { |key| root.join(key).exist? }).to eq([ false, true, true ])
    end
  end

  it "never prunes another deployment's backups" do
    in_temporary_root do |root|
      folder = described_class.new(root)
      folder.upload("backups/staging/2026-01-01T000000Z.tar.gz", StringIO.new("x"))

      folder.prune("backups/production", keep: "backups/production/latest")

      expect(root.join("backups/staging/2026-01-01T000000Z.tar.gz")).to exist
    end
  end

  it "still writes on the database's own disk, which covers a bad migration if not a lost disk" do
    in_temporary_root do |root|
      folder = described_class.new(root, apart_from: root)

      folder.upload("backups/production/latest", StringIO.new("x"))

      expect(root.join("backups/production/latest")).to exist
    end
  end

  it "says when it shares the database's disk, and so won't survive losing it" do
    in_temporary_root do |root|
      folder = described_class.new(root, apart_from: root)

      expect(folder.caveat).to match(/same disk as the database/)
    end
  end

  it "has nothing to say when it sits on another disk, or has nothing to compare with" do
    in_temporary_root do |root|
      folder = described_class.new(root)

      expect(folder.caveat).to be_nil
    end
  end
end
