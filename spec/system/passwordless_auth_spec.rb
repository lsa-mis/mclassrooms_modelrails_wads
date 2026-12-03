# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Passwordless-first auth", type: :system do
  # ---------------------------------------------------------------------------
  # Flow 1: brand-new user signs up via magic link — no password anywhere.
  #
  # The app default is :invite_only; open signups are required so the
  # sessions/lookups#create allows new-user registration. Use direct config
  # mutation (not allow stubs) so the change is visible on the Rack server
  # thread that Playwright drives — the same pattern used by
  # passwordless_join_link_spec.rb.
  # ---------------------------------------------------------------------------
  describe "brand-new user signs up via magic link, no password set" do
    around do |example|
      original_signup_mode = Rails.configuration.x.signup.mode
      Rails.configuration.x.signup.mode = :open
      example.run
    ensure
      Rails.configuration.x.signup.mode = original_signup_mode
    end

    it "creates the user without a password_digest" do
      email = "newbie-#{SecureRandom.hex(4)}@example.com"

      visit new_session_path
      token = request_magic_link(email)

      visit magic_link_callback_path(token: token)

      fill_in I18n.t("magic_link_callbacks.new_registration.first_name_label"), with: "New"
      fill_in I18n.t("magic_link_callbacks.new_registration.last_name_label"),  with: "Bie"
      click_button I18n.t("magic_link_callbacks.new_registration.submit")

      # Wait for registration to complete before querying the DB.
      expect(page).to have_text(I18n.t("magic_link_callbacks.create.registered"))

      user = User.find_by(email_address: email)
      expect(user).to be_present
      expect(user.has_password?).to be(false)
    end
  end

  # ---------------------------------------------------------------------------
  # Flow 2: an existing password-holder can fall back to their password.
  #
  # After entering their email, they land on check_email which shows a
  # "use password instead" link. Following it reaches the password form where
  # they can sign in with their stored credential.
  # ---------------------------------------------------------------------------
  describe "existing password-holder signs in via the password fallback" do
    it "follows the secondary link to the password form and signs in" do
      user = create(:user) # factory sets password: "SecureP@ssw0rd123!"

      visit new_session_path
      fill_in I18n.t("sessions.new.email_label"), with: user.email_address
      click_button I18n.t("sessions.new.continue")

      expect(page).to have_text(I18n.t("sessions.check_email.title"))

      find("summary", text: I18n.t("sessions.check_email.use_password")).click

      fill_in I18n.t("sessions.passwords.new.password_label"), with: "SecureP@ssw0rd123!"
      click_button I18n.t("sessions.passwords.new.submit")

      expect(page).to have_current_path(root_path)
    end

    it "keeps the address after a wrong password and puts focus on the error summary" do
      user = create(:user)

      visit new_session_path
      fill_in I18n.t("sessions.new.email_label"), with: user.email_address
      click_button I18n.t("sessions.new.continue")
      find("summary", text: I18n.t("sessions.check_email.use_password")).click

      fill_in I18n.t("sessions.passwords.new.password_label"), with: "wrongpassword"
      click_button I18n.t("sessions.passwords.new.submit")

      summary = find("[data-slot='error-summary']", text: I18n.t("sessions.create.failure"))
      expect(page).to have_field(I18n.t("sessions.new.email_label"), with: user.email_address)
      expect(summary).to match_selector(":focus")
    end
  end

  # "Forgot your password?" is a button_to that Turbo submits by fetch; a native submit follows the
  # redirect in this session (the same workaround as invite_only_signup_spec, passwordless_join_link_spec).
  describe "forgot-password flow lands on the change-password form" do
    it "issues a set_password magic link that redirects to edit_settings_password_path" do
      user = create(:user)

      visit new_session_path
      fill_in I18n.t("sessions.new.email_label"), with: user.email_address
      click_button I18n.t("sessions.new.continue")

      expect(page).to have_text(I18n.t("sessions.check_email.title"))

      find("summary", text: I18n.t("sessions.check_email.use_password")).click

      expect(page).to have_field(I18n.t("sessions.passwords.new.password_label"), wait: 5)

      # "Forgot your password?" is a button_to (POST to /password_reset) inside
      # a turbo_frame. The button_to form carries data-turbo-frame="_top" so
      # Turbo issues a fetch POST and re-renders check_email in the top frame.
      # We submit natively via execute_script to bypass Turbo's submit event
      # listener — HTMLFormElement.prototype.submit skips all event listeners —
      # so the browser issues a real browser-level POST and follows the render.
      perform_enqueued_jobs do
        page.execute_script(<<~JS)
          const form = document.querySelector("form[action*='password_reset']");
          if (form) { HTMLFormElement.prototype.submit.call(form); }
        JS

        # After the native POST, PasswordResetsController#create re-renders
        # check_email (including "Check your email" heading) inside the layout.
        # Wait for that heading to confirm the server rendered it.
        expect(page).to have_text(I18n.t("sessions.check_email.title"), wait: 10)
      end

      # The reset mail carries the app's set_password token; minting a second
      # one here would race the controller's and prove nothing about the mail.
      visit magic_link_callback_path(token: magic_link_token_from_email(user.email_address))
      click_button I18n.t("magic_link_callbacks.confirm.sign_in_button")

      expect(page).to have_current_path(edit_settings_password_path)
    end
  end
end
