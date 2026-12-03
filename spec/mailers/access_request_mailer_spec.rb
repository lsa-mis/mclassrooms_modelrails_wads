require "rails_helper"

RSpec.describe AccessRequestMailer, type: :mailer do
  def digest_for(operator = create(:user))
    described_class.digest(operator, 3)
  end

  it "goes to the operator" do
    operator = create(:user)

    mail = digest_for(operator)

    expect(mail.to).to eq([ operator.email_address ])
  end

  it "has a subject naming the count" do
    mail = digest_for

    expect(mail.subject).to eq(I18n.t("access_request_mailer.digest.subject", count: 3))
  end

  it "links to the console in both parts" do
    mail = digest_for

    expect(mail.html_part.body.decoded).to include(operations_access_requests_url)
    expect(mail.text_part.body.decoded).to include(operations_access_requests_url)
  end

  it "says how many but never names an address" do
    create(:access_request, email_address: "stranger@example.com")

    mail = digest_for

    expect(mail.body.encoded).not_to include("stranger@example.com")
    expect(mail.text_part.body.decoded).to include(I18n.t("access_request_mailer.digest.body", count: 3))
  end
end
