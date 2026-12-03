require "rails_helper"

RSpec.describe "Magic link sign-in", type: :system do
  describe "existing passwordless user" do
    it "sends a magic link and signs the user in when they click it" do
      user = create(:user)
      user.update_column(:password_digest, nil)

      visit new_session_path

      token = request_magic_link(user.email_address)
      expect(page).to have_text(user.email_address)

      visit magic_link_callback_path(token: token)
      click_button I18n.t("magic_link_callbacks.confirm.sign_in_button")

      expect(page).to have_text(I18n.t("magic_link_callbacks.show.signed_in"))
    end
  end

  describe "existing user with password" do
    it "sends a magic link and shows a 'use password instead' link" do
      user = create(:user)

      visit new_session_path

      # Magic-link is now the default for ALL users; password-holders also land here
      token = request_magic_link(user.email_address)
      expect(page).to have_text(user.email_address)

      # The password escape hatch is inline, so the address never rides in a URL.
      expect(page).to have_css("summary", text: I18n.t("sessions.check_email.use_password"))
      expect(page).to have_no_link(href: /email_address=/)

      visit magic_link_callback_path(token: token)
      click_button I18n.t("magic_link_callbacks.confirm.sign_in_button")

      expect(page).to have_text(I18n.t("magic_link_callbacks.show.signed_in"))
    end
  end

  describe "expired token" do
    it "rejects the token and shows an error" do
      user = create(:user)
      token = MagicLinkToken.create_for_email(user.email_address)
      MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token)).update!(expires_at: 20.minutes.ago)

      visit magic_link_callback_path(token: token)

      expect(page).to have_text(I18n.t("magic_link_callbacks.show.invalid"))
    end
  end

  describe "invalid token" do
    it "rejects and shows an error" do
      visit magic_link_callback_path(token: "bogus-token")

      expect(page).to have_text(I18n.t("magic_link_callbacks.show.invalid"))
    end
  end

  describe "confirmation page accessibility (SEC-5)" do
    it "renders the sign-in confirmation accessibly in both themes" do
      user = create(:user)
      axe_options = { runOnly: { type: "tag", values: [ "wcag2aaa" ] } }

      token = MagicLinkToken.create_for_email(user.email_address)
      visit magic_link_callback_path(token: token)
      expect(page).to have_button(I18n.t("magic_link_callbacks.confirm.sign_in_button"))
      expect(page).to have_link(I18n.t("magic_link_callbacks.confirm.cancel"))
      expect(axe_clean_in_both_themes?(axe_options)).to be(true),
        "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
    end
  end

  describe "already-consumed token" do
    it "rejects a token that was already used" do
      user = create(:user)
      raw_token = MagicLinkToken.create_for_email(user.email_address)

      visit magic_link_callback_path(token: raw_token)
      click_button I18n.t("magic_link_callbacks.confirm.sign_in_button")
      expect(page).to have_text(I18n.t("magic_link_callbacks.show.signed_in"))

      # Token was consumed on confirm. Visiting it again must not offer the
      # confirm button (the refusal), and — since this browser is signed in as
      # the link's owner — must say so rather than call the link expired.
      visit magic_link_callback_path(token: raw_token)
      expect(page).to have_no_button(I18n.t("magic_link_callbacks.confirm.sign_in_button"))
      expect(page).to have_text(I18n.t("authentication.already_signed_in"))
      expect(page).to have_no_text(I18n.t("magic_link_callbacks.show.invalid"))
    end
  end
end
