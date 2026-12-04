require "rails_helper"

RSpec.describe AuthenticationMailer, type: :mailer do
  describe "#verification_email" do
    def unverified_authentication(user = create(:user, :no_authentications))
      create(:authentication, user: user, verified_at: nil)
    end

    it "sends to the user's email" do
      user = create(:user, :no_authentications)
      authentication = unverified_authentication(user)

      mail = described_class.verification_email(authentication)

      expect(mail.to).to eq([ user.email_address ])
    end

    it "includes the verification link" do
      authentication = unverified_authentication

      mail = described_class.verification_email(authentication)

      expect(mail.body.encoded).to include(email_verification_path)
    end
  end

  describe "#link_verification_email" do
    def google_link_mail
      user = create(:user, :no_authentications, first_name: "Alice", email_address: "alice@home.com")
      authentication = user.authentications.create!(
        provider: "google",
        uid: "12345",
        email: "alice.work@gmail.com",
        verified_at: nil
      )
      described_class.link_verification_email(authentication)
    end

    it "addresses the OAuth-returned email, not the primary email" do
      mail = google_link_mail

      expect(mail.to).to eq([ "alice.work@gmail.com" ])
    end

    it "names the provider in the subject" do
      mail = google_link_mail

      expect(mail.subject).to include("Google")
    end

    it "names the app in the subject" do
      mail = google_link_mail

      expect(mail.subject).to include(I18n.t("application.name"))
    end

    it "includes the verification URL in the body, with the token in the query string" do
      mail = google_link_mail

      expect(mail.body.encoded).to include("/connected_accounts/verify?token=")
    end

    it "addresses the user by first name" do
      mail = google_link_mail

      expect(mail.body.encoded).to include("Alice")
    end

    it "renders both HTML and text parts" do
      mail = google_link_mail

      expect(mail.html_part).to be_present
      expect(mail.text_part).to be_present
    end

    it "wraps the HTML in a <html lang='en'> element (WCAG 3.1.1)" do
      mail = google_link_mail

      expect(mail.html_part.body.encoded).to include('<html lang="en">')
    end

    it "includes a preheader snippet for inbox preview" do
      mail = google_link_mail

      html = mail.html_part.body.encoded
      preheader_match = html.match(/<span[^>]*class="preheader"[^>]*>([^<]*)<\/span>/)
      expect(preheader_match).not_to be_nil, "expected a <span class='preheader'> snippet near the top of the body"
      expect(preheader_match[1].strip).to be_present
    end

    it "renders exactly one <html> element (layout-wrapped, not nested)" do
      mail = google_link_mail

      expect(mail.html_part.body.encoded.scan(/<html[^>]*>/i).length).to eq(1)
    end
  end

  describe "#collision_alert" do
    def collision_alert_to_alice
      legitimate_user = create(:user, first_name: "Alice", email_address: "alice@example.com")
      described_class.collision_alert(legitimate_user, "Google")
    end

    it "addresses the legitimate owner of the OAuth identity" do
      mail = collision_alert_to_alice

      expect(mail.to).to eq([ "alice@example.com" ])
    end

    it "names the provider in the subject" do
      mail = collision_alert_to_alice

      expect(mail.subject).to include("Google")
    end

    it "names the app in the subject" do
      mail = collision_alert_to_alice

      expect(mail.subject).to include(I18n.t("application.name"))
    end

    it "addresses the user by first name" do
      mail = collision_alert_to_alice

      expect(mail.body.encoded).to include("Alice")
    end

    it "links to the connected accounts page" do
      mail = collision_alert_to_alice

      expect(mail.body.encoded).to include("/settings/connected_accounts")
    end

    it "renders both HTML and text parts" do
      mail = collision_alert_to_alice

      expect(mail.html_part).to be_present
      expect(mail.text_part).to be_present
    end

    it "wraps the HTML in a <html lang='en'> element (WCAG 3.1.1)" do
      mail = collision_alert_to_alice

      expect(mail.html_part.body.encoded).to include('<html lang="en">')
    end

    it "states the user's account is unaffected (defense-in-depth, not breach notice)" do
      mail = collision_alert_to_alice

      expect(mail.body.encoded.downcase).to include("blocked")
    end
  end
end
