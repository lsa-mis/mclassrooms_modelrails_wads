require "rails_helper"

RSpec.describe AccessRequestDigestJob, type: :job do
  include ActionMailer::TestHelper

  def two_operators
    create_list(:user, 2, :operator)
  end

  it "runs on the mailers queue" do
    expect(described_class.queue_name).to eq("mailers")
  end

  it "sends nothing when there are no new requests" do
    stub_access_requests
    two_operators

    expect { described_class.perform_now }.not_to have_enqueued_mail(AccessRequestMailer, :digest)
  end

  it "sends nothing when the feature is off" do
    stub_access_requests(enabled: false)
    two_operators
    create_list(:access_request, 2)

    expect { described_class.perform_now }.not_to have_enqueued_mail(AccessRequestMailer, :digest)
  end

  it "sends each operator one digest with the count" do
    stub_access_requests
    two_operators
    create_list(:access_request, 3)

    expect { described_class.perform_now }
      .to have_enqueued_mail(AccessRequestMailer, :digest).with(an_instance_of(User), 3).twice
  end

  it "puts the count, and no requester's address, in the digest" do
    operator = create(:user, :operator)
    requests = create_list(:access_request, 3)

    mail = AccessRequestMailer.digest(operator, 3)

    expect(mail.body.encoded).to include(I18n.t("access_request_mailer.digest.body", count: 3))
    expect(mail.body.encoded).not_to include(requests.first.email_address)
  end

  it "counts a request once" do
    stub_access_requests
    two_operators
    create_list(:access_request, 3)
    described_class.perform_now

    expect { described_class.perform_now }.not_to have_enqueued_mail(AccessRequestMailer, :digest)
  end

  it "counts a request that arrives after the run on the next day" do
    stub_access_requests
    two_operators
    create(:access_request)
    described_class.perform_now
    create(:access_request)

    expect { described_class.perform_now }
      .to have_enqueued_mail(AccessRequestMailer, :digest).with(an_instance_of(User), 1).twice
  end

  it "warns in the log, and still stamps, when no operator can be told" do
    stub_access_requests
    two_operators.each { |user| Operatorship.find_by!(user: user).revoke! }
    request = create(:access_request)
    allow(Rails.logger).to receive(:warn).and_call_original

    expect { described_class.perform_now }.not_to have_enqueued_mail(AccessRequestMailer, :digest)

    expect(Rails.logger).to have_received(:warn).with(/no operator/).once
    expect(request.reload.digested_at).to be_present
  end

  it "writes no audit row when it stamps requests" do
    stub_access_requests
    two_operators
    create(:access_request)

    expect { described_class.perform_now }.not_to change(ActivityLog, :count)
  end

  it "skips a discarded operator" do
    stub_access_requests
    _kept, discarded = two_operators
    Operatorship.find_by!(user: discarded).revoke!
    create(:access_request)

    expect { described_class.perform_now }.to have_enqueued_mail(AccessRequestMailer, :digest).once
  end

  it "skips a suspended operator" do
    stub_access_requests
    active, suspended = two_operators
    suspended.update!(suspended_at: Time.current)
    create(:access_request)

    expect { described_class.perform_now }.to have_enqueued_mail(AccessRequestMailer, :digest).once

    expect(enqueued_jobs.last[:args].to_s).to include(active.to_global_id.to_s)
    expect(enqueued_jobs.last[:args].to_s).not_to include(suspended.to_global_id.to_s)
  end

  it "leaves decided requests out of the count" do
    stub_access_requests
    operator, _other = two_operators
    create(:access_request).admit!(by: operator)

    expect { described_class.perform_now }.not_to have_enqueued_mail(AccessRequestMailer, :digest)
  end
end
