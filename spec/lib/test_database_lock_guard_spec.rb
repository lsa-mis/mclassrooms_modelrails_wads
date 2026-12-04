require "rails_helper"

# The template's single-host topology means one SQLite file per test database,
# and config/database.yml installs a 5s Ruby-level busy handler (#304). Two
# processes on the same test DB therefore do not fail fast — every contended
# statement waits out the handler before raising, so a 12-minute suite crawls
# for over an hour and sheds failures scattered across unrelated files, none of
# which name the cause.
#
# Observed in a fork on 2026-08-05: 85 minutes, 30+ phantom failures. Killing it
# made things worse — `pkill -f "bundle exec rspec"` matched the wrapper and
# orphaned the child, which kept the WAL lock, so every later run failed in
# `create(:workspace)`.
RSpec.describe TestDatabaseLockGuard do
  def lsof_installed? = system("command -v lsof > /dev/null 2>&1")

  def held_by_another_process(path, pgroup: true)
    reader, writer = IO.pipe
    holder = Process.spawn(RbConfig.ruby, "-e", "f = File.open(ARGV[0]); puts :ready; $stdout.flush; sleep", path,
                           out: writer, pgroup: pgroup)
    writer.close
    reader.gets
    yield holder
  ensure
    Process.kill("KILL", holder) if holder
    Process.wait(holder) if holder
    reader&.close
  end

  describe ".database_path" do
    it "names the plain runner's database" do
      expect(described_class.database_path(env_number: nil)).to end_with("storage/test.sqlite3")
    end

    # Workers are safe from each other precisely because the file differs —
    # the guard has to check the file THIS process will open, not a fixed one.
    it "names a parallel worker's own database" do
      expect(described_class.database_path(env_number: "4")).to end_with("storage/test4.sqlite3")
    end

    # The trap the database.yml comment records: TEST_ENV_NUMBER is "" for
    # worker 1, so it shares storage/test.sqlite3 with a plain `bundle exec
    # rspec`. A parallel run and a plain run DO collide.
    it "treats worker 1 as sharing the plain runner's database" do
      expect(described_class.database_path(env_number: "")).to eq(described_class.database_path(env_number: nil))
    end
  end

  describe ".verify!" do
    it "passes when nothing else holds the database" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "probe.sqlite3")
        File.write(path, "")

        expect { described_class.verify!(path) }.not_to raise_error
      end
    end

    it "raises, naming the process, when another runner holds it" do
      skip "lsof is not installed" unless lsof_installed?

      Dir.mktmpdir do |dir|
        path = File.join(dir, "probe.sqlite3")
        File.write(path, "")

        held_by_another_process(path) do |pid|
          expect { described_class.verify!(path) }
            .to raise_error(described_class::ContendedDatabaseError, /PID #{pid}\b.*ruby/)
        end
      end
    end

    it "names the remedy rather than only the problem" do
      skip "lsof is not installed" unless lsof_installed?

      Dir.mktmpdir do |dir|
        path = File.join(dir, "probe.sqlite3")
        File.write(path, "")

        held_by_another_process(path) do
          expect { described_class.verify!(path) }.to raise_error(described_class::ContendedDatabaseError, /kill/)
        end
      end
    end

    # A missing lsof must not break the suite — the guard is a convenience, and
    # failing closed on a tooling gap would be worse than the hazard.
    it "stays quiet when lsof is unavailable" do
      skip "lsof is not installed" unless lsof_installed?

      Dir.mktmpdir do |dir|
        path = File.join(dir, "probe.sqlite3")
        File.write(path, "")
        allow(described_class).to receive(:lsof_available?).and_return(false)

        held_by_another_process(path) do
          expect { described_class.verify!(path) }.not_to raise_error
        end
      end
    end

    # Parallel workers are forked from the runner and share its group, so they are not contenders.
    it "ignores a process in this run's own process group" do
      skip "lsof is not installed" unless lsof_installed?

      Dir.mktmpdir do |dir|
        path = File.join(dir, "probe.sqlite3")
        File.write(path, "")

        held_by_another_process(path, pgroup: false) do
          expect { described_class.verify!(path) }.not_to raise_error
        end
      end
    end

    it "ignores this process's own hold on the file" do
      skip "lsof is not installed" unless lsof_installed?

      Dir.mktmpdir do |dir|
        path = File.join(dir, "probe.sqlite3")
        File.write(path, "")

        File.open(path) do
          expect { described_class.verify!(path) }.not_to raise_error
        end
      end
    end
  end
end
