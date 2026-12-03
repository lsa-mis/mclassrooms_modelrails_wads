require "rails_helper"

RSpec.describe MagicLinkMailer, type: :mailer do
  describe "#sign_in_link" do
    def token_for(user)
      MagicLinkToken.create_for_email(user.email_address)
    end

    it "sends to the user's email" do
      user = create(:user)
      token = token_for(user)

      mail = described_class.sign_in_link(user.email_address, token)

      expect(mail.to).to eq([ user.email_address ])
    end

    it "includes the magic link token in the body" do
      user = create(:user)
      token = token_for(user)

      mail = described_class.sign_in_link(user.email_address, token)

      expect(mail.body.encoded).to include(token)
    end

    it "has a subject" do
      user = create(:user)
      token = token_for(user)

      mail = described_class.sign_in_link(user.email_address, token)

      expect(mail.subject).to be_present
    end
  end

  describe "#registration_link" do
    def registration_token
      MagicLinkToken.create_for_email("newuser@example.com")
    end

    it "sends to the provided email" do
      token = registration_token

      mail = described_class.registration_link("newuser@example.com", token)

      expect(mail.to).to eq([ "newuser@example.com" ])
    end

    it "includes the registration token in the body" do
      token = registration_token

      mail = described_class.registration_link("newuser@example.com", token)

      expect(mail.body.encoded).to include(token)
    end

    it "has a subject" do
      token = registration_token

      mail = described_class.registration_link("newuser@example.com", token)

      expect(mail.subject).to be_present
    end

    it "leaves out the admitted-only OAuth line for an address nobody admitted" do
      allow(Rails.configuration.x.signup).to receive(:access_requests).and_return(true)
      token = registration_token

      mail = described_class.registration_link("newuser@example.com", token)

      [ I18n.t("magic_link_mailer.registration_link.oauth_unavailable"), I18n.t("magic_link_mailer.registration_link.admitted") ].each do |line|
        expect(mail.text_part.body.decoded).not_to include(line)
        expect(Capybara.string(mail.html_part.body.decoded)).to have_no_text(line)
      end
    end

    it "tells an admitted address it was admitted and how to get a fresh link" do
      allow(Rails.configuration.x.signup).to receive(:access_requests).and_return(true)
      create(:access_request, email_address: "newuser@example.com", admitted_at: Time.current)
      token = registration_token

      mail = described_class.registration_link("newuser@example.com", token)
      text = mail.text_part.body.decoded
      html = Capybara.string(mail.html_part.body.decoded)

      [ I18n.t("magic_link_mailer.registration_link.admitted"), I18n.t("magic_link_mailer.registration_link.expired_link") ].each do |line|
        expect(text).to include(line)
        expect(html).to have_text(line)
      end
      expect(text).to include(new_session_url)
      expect(html).to have_link(href: new_session_url)
    end

    it "computes admission once per mail, not once per template part" do
      allow(Rails.configuration.x.signup).to receive(:access_requests).and_return(true)
      allow(AccessRequest).to receive(:admitted?).and_call_original
      token = registration_token

      described_class.registration_link("newuser@example.com", token).deliver_now

      expect(AccessRequest).to have_received(:admitted?).once
    end
  end
end
