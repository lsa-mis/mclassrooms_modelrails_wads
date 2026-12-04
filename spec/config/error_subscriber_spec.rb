require "rails_helper"

# Handled Rails.error reports reach nothing without a subscriber (#1209).
RSpec.describe "Handled error reports" do
  around do |example|
    previous = Rails.logger
    example.run
  ensure
    Rails.logger = previous
  end

  def capture_rails_log
    StringIO.new.tap { |io| Rails.logger = ActiveSupport::TaggedLogging.new(Logger.new(io)) }
  end

  it "reach the log, with their context and source" do
    logged = capture_rails_log

    Rails.error.report(
      ArgumentError.new("boom"),
      handled: true,
      source: "spec.error_subscriber",
      context: { workspace_id: 42 }
    )

    output = logged.string
    expect(output).to include("ArgumentError"), "the exception class is missing from the log line"
    expect(output).to include("boom"), "the message is missing"
    expect(output).to include("spec.error_subscriber"), "the source tag is missing"
    expect(output).to include("workspace_id"), "the context is missing"
  end

  it "distinguishes an unhandled report" do
    logged = capture_rails_log

    Rails.error.report(RuntimeError.new("fatal"), handled: false, source: "spec.error_subscriber")

    expect(logged.string).to match(/unhandled/i),
      "an unhandled report reads the same as a handled one, so severity is unreadable"
  end

  # A raising subscriber would surface the very errors its callers rescue.
  it "never lets a reporting failure escape to the caller" do
    allow(Rails.logger).to receive(:error).and_raise(IOError, "log device went away")

    expect {
      Rails.error.report(ArgumentError.new("boom"), handled: true, source: "spec.error_subscriber")
    }.not_to raise_error
  end
end
