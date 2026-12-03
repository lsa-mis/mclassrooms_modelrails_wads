require "rails_helper"

RSpec.describe ParallelExampleCountFormatter do
  # The counts go under a stubbed Rails.root: this spec runs inside a parallel worker, and
  # writing to the real counts dir would clobber a sibling's count and trip bin/parallel-rspec's parity gate.
  def in_counts_dir
    Dir.mktmpdir do |dir|
      allow(Rails).to receive(:root).and_return(Pathname.new(dir))
      yield Pathname.new(dir).join("tmp/parallel_example_counts")
    end
  end

  def with_worker_number(number)
    original = ENV["TEST_ENV_NUMBER"]
    ENV["TEST_ENV_NUMBER"] = number
    yield
  ensure
    original.nil? ? ENV.delete("TEST_ENV_NUMBER") : ENV["TEST_ENV_NUMBER"] = original
  end

  def summary_with(example_count:)
    RSpec::Core::Notifications::SummaryNotification.new(
      1.0, Array.new(example_count), [], [], 0.1, 0
    )
  end

  it "writes this worker's executed example count to its counts file" do
    in_counts_dir do |counts_dir|
      with_worker_number("3") do
        described_class.new(nil).dump_summary(summary_with(example_count: 7))
      end

      expect(counts_dir.join("3.count").read).to eq("7")
    end
  end

  it "names worker 1's file '1' (its TEST_ENV_NUMBER is the empty string)" do
    in_counts_dir do |counts_dir|
      with_worker_number("") do
        described_class.new(nil).dump_summary(summary_with(example_count: 5))
      end

      expect(counts_dir.join("1.count").read).to eq("5")
    end
  end
end
