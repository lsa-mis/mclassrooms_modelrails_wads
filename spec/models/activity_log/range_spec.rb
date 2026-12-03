require "rails_helper"

RSpec.describe ActivityLog::Range do
  def amsterdam = ActiveSupport::TimeZone["Europe/Amsterdam"]

  def resolve(key:, from: nil, to: nil)
    described_class.resolve(key: key, from: from, to: to, zone: amsterdam)
  end

  around { |ex| travel_to(Time.utc(2026, 9, 17, 12, 0, 0)) { ex.run } }

  it "defaults to the last 30 days, from the start of that day in the zone" do
    range = resolve(key: nil)

    expect(range.key).to eq("30d")
    expect(range).to be_bounded
    expect(range.from).to eq(amsterdam.parse("2026-08-18 00:00:00"))
    expect(range.to).to eq(amsterdam.now)
  end

  it "resolves the 24-hour preset" do
    range = resolve(key: "24h")

    expect(range.from).to eq(amsterdam.now - 24.hours)
  end

  it "resolves the 7-day preset from the start of that day" do
    range = resolve(key: "7d")

    expect(range.from).to eq(amsterdam.parse("2026-09-10 00:00:00"))
  end

  it "leaves the all-time preset unbounded" do
    range = resolve(key: "all")

    expect(range).not_to be_bounded
  end

  it "reads a custom range inclusively in the zone and swaps inverted bounds" do
    range = resolve(key: "custom", from: "2026-09-17", to: "2026-09-03")

    expect(range).to be_custom
    expect(range.from).to eq(amsterdam.parse("2026-09-03 00:00:00"))
    expect(range.to).to eq(amsterdam.parse("2026-09-17 23:59:59.999999999"))
    expect(range.from_date).to eq(Date.new(2026, 9, 3))
  end

  it "falls back to the default on an unknown key" do
    range = resolve(key: "yesterday")

    expect(range.key).to eq("30d")
  end

  it "falls back to the default on an unparseable custom date" do
    range = resolve(key: "custom", from: "nope", to: "2026-09-17")

    expect(range.key).to eq("30d")
  end

  it "falls back to the default on a custom range with no dates" do
    range = resolve(key: "custom")

    expect(range.key).to eq("30d")
  end
end
