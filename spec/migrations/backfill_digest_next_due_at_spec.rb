# frozen_string_literal: true

require "rails_helper"
require_relative "../../db/migrate/20260501002109_backfill_digest_next_due_at"

RSpec.describe BackfillDigestNextDueAt do
  def run(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  def prefs_without_due_date
    row = create(:user).preferences!
    row.update_columns(digest_next_due_at: nil)
    row
  end

  it "gives every existing row a due date within the next 24 hours" do
    rows = Array.new(3) { prefs_without_due_date }

    run(:up)

    due = rows.map { |row| row.reload.digest_next_due_at }
    expect(due).to all(be_between(Time.current, 24.hours.from_now))
  end

  it "spreads the due dates instead of stamping one moment on every row" do
    rows = Array.new(6) { prefs_without_due_date }

    freeze_time { run(:up) }

    expect(rows.map { |row| row.reload.digest_next_due_at }.uniq.size).to be > 1
  end

  it "clears the due dates when rolled back" do
    row = prefs_without_due_date
    run(:up)

    run(:down)

    expect(row.reload.digest_next_due_at).to be_nil
  end
end
