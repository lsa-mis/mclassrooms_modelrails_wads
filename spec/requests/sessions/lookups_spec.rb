require "rails_helper"

# The email-first step of signing in: POST /session/lookup creates an email
# lookup, which sends the right magic link and renders the next step inline.
# Was SessionsController#lookup (#1007); the path helper is unchanged.
RSpec.describe "Session Lookups", type: :request do
  describe "POST /session/lookup (passwordless-first)" do
    it "sends a magic link to a password user instead of going straight to the password form" do
      user = create(:user) # has a password

      expect {
        post session_lookup_path, params: { email_address: user.email_address }
      }.to change { MagicLinkToken.where(email: user.email_address).count }.by(1)
      expect(response.body).to include(I18n.t("sessions.check_email.title"))
      expect(response.body).to include(I18n.t("sessions.check_email.use_password")) # secondary link present
    end

    it "sends nothing to a new email when signups are closed, and says what it says to a known one" do
      stub_signup_mode(:invite_only)

      expect {
        post session_lookup_path, params: { email_address: "newcomer@example.com" }
      }.not_to change(MagicLinkToken, :count)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("sessions.check_email.title"))
    end
  end

  describe "POST /session/lookup (smart routing)" do
    context "user with password" do
      it "returns check_email with secondary password link (passwordless-first)" do
        user = create(:user)

        post session_lookup_path, params: { email_address: user.email_address }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("sessions.check_email.title"))
        expect(response.body).to include(I18n.t("sessions.check_email.use_password"))
      end

      it "offers the password form inline, so the address never travels in a URL" do
        user = create(:user)

        post session_lookup_path, params: { email_address: user.email_address }
        page = Capybara.string(response.body)
        expect(page).to have_css("details form[action='#{session_path}']", visible: :all)
        expect(response.body).not_to include("email_address=")
      end
    end

    context "user without password" do
      def passwordless_user
        create(:user).tap { |user| user.update_column(:password_digest, nil) }
      end

      it "offers the password form all the same, so the page says nothing about who holds one" do
        user = passwordless_user

        post session_lookup_path, params: { email_address: user.email_address }
        expect(response.body).to include(I18n.t("sessions.check_email.use_password"))
      end

      it "shows check email confirmation inline" do
        user = passwordless_user

        post session_lookup_path, params: { email_address: user.email_address }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("sessions.check_email.title"))
        expect(response.body).to include(user.email_address)
        expect(response.body).to include(I18n.t("sessions.check_email.expiry"))
        expect(response.body).to include('role="status"')
      end
    end

    context "non-existent email" do
      it "shows check email when signups are open (no information leakage)" do
        stub_signup_mode(:open)

        post session_lookup_path, params: { email_address: "ghost@example.com" }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("sessions.check_email.title"))
        expect(response.body).to include("ghost@example.com")
        expect(response.body).to include(I18n.t("sessions.check_email.use_password"))
      end

      it "shows the same check email page inside the frame when signups are closed" do
        stub_signup_mode(:invite_only)

        post session_lookup_path, params: { email_address: "ghost@example.com" }
        expect(response).to have_http_status(:ok)
        frame = Capybara.string(response.body).find("turbo-frame#sign_in_form", visible: :all)
        expect(frame).to have_text(I18n.t("sessions.check_email.title"))
      end
    end

    context "an address with an access request, under invite-only sign-up" do
      def invite_only_with_access_requests
        stub_signup_mode(:invite_only)
        stub_access_requests
      end

      around do |example|
        original = Rails.cache
        Rails.cache = ActiveSupport::Cache::MemoryStore.new
        example.run
      ensure
        Rails.cache = original
      end

      it "sends a registration link each time an admitted address asks, 20 minutes apart" do
        email = "admitted@example.com"
        invite_only_with_access_requests
        create(:access_request, email_address: email, admitted_at: Time.current)

        expect {
          post session_lookup_path, params: { email_address: email }
        }.to have_enqueued_mail(MagicLinkMailer, :registration_link)

        travel 20.minutes
        expect {
          post session_lookup_path, params: { email_address: email }
        }.to have_enqueued_mail(MagicLinkMailer, :registration_link)
        expect(response.body).to include(I18n.t("sessions.check_email.title"))
      end

      it "sends nothing while the request is pending" do
        email = "admitted@example.com"
        invite_only_with_access_requests
        create(:access_request, email_address: email)

        expect {
          post session_lookup_path, params: { email_address: email }
        }.not_to have_enqueued_mail(MagicLinkMailer)
        expect(response.body).to include(I18n.t("sessions.check_email.title"))
      end
    end

    context "invalid email format" do
      it "rejects email without a domain TLD" do
        post session_lookup_path, params: { email_address: "hd@acme" }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("sessions.lookups.create.invalid_email"))
      end

      it "rejects email without any structure" do
        post session_lookup_path, params: { email_address: "notanemail" }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("sessions.lookups.create.invalid_email"))
      end

      it "re-renders a form that posts the address under the name the controller reads" do
        post session_lookup_path, params: { email_address: "notanemail" }
        field = Capybara.string(response.body).find("turbo-frame#sign_in_form input[type='email']")
        expect(field[:name]).to eq("email_address")
      end

      it "accepts the corrected address from that re-rendered form" do
        post session_lookup_path, params: { email_address: "notanemail" }
        name = Capybara.string(response.body).find("input[type='email']")[:name]
        post session_lookup_path, params: { name => "someone@example.com" }
        expect(response.body).to include(I18n.t("sessions.check_email.title"))
      end

      it "rejects blank email" do
        post session_lookup_path, params: { email_address: "" }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("sessions.lookups.create.invalid_email"))
      end
    end
  end
end
