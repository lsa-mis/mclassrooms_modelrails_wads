require "rails_helper"

RSpec.describe AccessRequestSweepJob, type: :job do
  def request_aged(days, **attrs)
    create(:access_request, **attrs).tap { |r| r.update_columns(created_at: days.days.ago) }
  end

  it "deletes requests older than 180 days and keeps newer ones, whatever their state" do
    old = request_aged(181)
    old_admitted = request_aged(181, admitted_at: 200.days.ago)
    recent = request_aged(179)
    recent_declined = request_aged(179, declined_at: 1.day.ago)

    described_class.perform_now

    expect(AccessRequest.where(id: [ old.id, old_admitted.id ])).to be_empty
    expect(AccessRequest.where(id: [ recent.id, recent_declined.id ]).count).to eq(2)
  end

  it "counts the 180 days from the decision, so an old request admitted recently is kept" do
    admitted_recently = request_aged(300, admitted_at: 1.day.ago)
    declined_recently = request_aged(300, declined_at: 179.days.ago)
    declined_long_ago = request_aged(300, declined_at: 181.days.ago)

    described_class.perform_now

    expect(AccessRequest.where(id: [ admitted_recently.id, declined_recently.id ]).count).to eq(2)
    expect(AccessRequest.exists?(declined_long_ago.id)).to be(false)
  end

  it "runs on the low queue" do
    expect(described_class.queue_name).to eq("low")
  end
end
