require "rails_helper"

RSpec.describe "Operations access requests", type: :request do
  def registration_mails
    ActionMailer::Base.deliveries.select { |m| m.subject == I18n.t("magic_link_mailer.registration_link.subject") }
  end

  def hopeful_request
    create(:access_request, email_address: "hopeful@example.com")
  end

  def signed_in_operator
    operator = create(:user, :operator)
    sign_in(operator)
    operator
  end

  describe "as a non-operator" do
    it "answers 404 to the list" do
      configure_invite_only_signup
      sign_in(create(:user))

      get operations_access_requests_path

      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 to admit and leaves the request undecided" do
      configure_invite_only_signup
      access_request = hopeful_request
      sign_in(create(:user))

      post operations_access_request_admission_path(access_request)

      expect(response).to have_http_status(:not_found)
      expect(access_request.reload).to have_attributes(admitted_at: nil, declined_at: nil)
    end

    it "answers 404 to decline and leaves the request undecided" do
      configure_invite_only_signup
      access_request = hopeful_request
      sign_in(create(:user))

      post operations_access_request_decline_path(access_request)

      expect(response).to have_http_status(:not_found)
      expect(access_request.reload).to have_attributes(admitted_at: nil, declined_at: nil)
    end
  end

  describe "as an operator" do
    it "lists pending requests newest first, ahead of decided ones" do
      configure_invite_only_signup
      operator = signed_in_operator
      hopeful_request
      create(:access_request, email_address: "older@example.com", created_at: 2.days.ago)
      decided = create(:access_request, email_address: "decided@example.com", created_at: 1.minute.from_now)
      decided.decline!(by: operator)

      get operations_access_requests_path

      rows = Capybara.string(response.body).all("tbody tr").map(&:text)
      expect(rows.map { |row| row[/\S+@example\.com/] })
        .to eq([ "hopeful@example.com", "older@example.com", "decided@example.com" ])
      expect(rows.last).to include(I18n.t("operations.access_requests.index.status.declined"))
    end

    it "links the list from the operations nav while access requests are on" do
      configure_invite_only_signup
      signed_in_operator
      nav = "nav[aria-label='#{I18n.t('operations.area.nav_label')}']"

      get operations_workspaces_path

      expect(Capybara.string(response.body).find(nav))
        .to have_link(I18n.t("operations.nav.access_requests"), href: operations_access_requests_path)
    end

    it "does not link the list from the operations nav once access requests are off" do
      configure_invite_only_signup(access_requests: false)
      signed_in_operator
      nav = "nav[aria-label='#{I18n.t('operations.area.nav_label')}']"

      get operations_workspaces_path

      expect(Capybara.string(response.body).find(nav)).to have_no_link(I18n.t("operations.nav.access_requests"))
    end

    it "404s the list when access requests are switched off" do
      configure_invite_only_signup(access_requests: false)
      signed_in_operator

      get operations_access_requests_path

      expect(response).to have_http_status(:not_found)
    end

    it "404s an admission when access requests are switched off" do
      configure_invite_only_signup(access_requests: false)
      signed_in_operator
      access_request = hopeful_request

      post operations_access_request_admission_path(access_request)

      expect(response).to have_http_status(:not_found)
      expect(access_request.reload.admitted_at).to be_nil
    end

    describe "POST admission" do
      it "admits, records the operator, and enqueues exactly one registration link" do
        configure_invite_only_signup
        operator = signed_in_operator
        access_request = hopeful_request

        expect {
          post operations_access_request_admission_path(access_request)
        }.to have_enqueued_mail(MagicLinkMailer, :registration_link).exactly(:once)

        expect(access_request.reload.admitted_by).to eq(operator)
        expect(response).to redirect_to(operations_access_requests_path)
        expect(flash[:notice]).to eq(I18n.t("operations.access_requests.admissions.create.success"))
      end

      # Review Focus 3: a double submit is one decision, one email, one audit row.
      it "sends one mail and writes one ActivityLog when admit is posted twice" do
        configure_invite_only_signup
        signed_in_operator
        access_request = hopeful_request

        expect {
          perform_enqueued_jobs do
            2.times { post operations_access_request_admission_path(access_request) }
          end
        }.to change(ActivityLog, :count).by(1)

        expect(registration_mails.map(&:to)).to eq([ [ "hopeful@example.com" ] ])
        expect(flash[:alert]).to eq(I18n.t("operations.access_requests.admissions.create.already_decided"))
      end

      it "removes the request and sends nothing when the address already has an account" do
        configure_invite_only_signup
        signed_in_operator
        access_request = hopeful_request
        create(:user, email_address: access_request.email_address)

        expect {
          post operations_access_request_admission_path(access_request)
        }.not_to have_enqueued_mail

        expect(AccessRequest.exists?(access_request.id)).to be(false)
        expect(response).to redirect_to(operations_access_requests_path)
        expect(flash[:alert]).to eq(I18n.t("operations.access_requests.admissions.create.already_has_account"))
      end

      it "reports an admission whose email the throttle held back" do
        configure_invite_only_signup
        signed_in_operator
        access_request = hopeful_request
        allow(MagicLinkDelivery).to receive(:deliver).and_return(false)

        post operations_access_request_admission_path(access_request)

        expect(access_request.reload.admitted_at).to be_present
        expect(flash[:alert]).to eq(I18n.t("operations.access_requests.admissions.create.unsent"))
      end

      # Review Focus 5: the email says how to get in, and OAuth still refuses the address.
      it "tells the admitted person to use the link" do
        configure_invite_only_signup
        signed_in_operator
        access_request = hopeful_request

        perform_enqueued_jobs { post operations_access_request_admission_path(access_request) }

        mail = registration_mails.sole
        oauth_line = I18n.t("magic_link_mailer.registration_link.oauth_unavailable")
        expect(mail.text_part.body.decoded).to include(oauth_line)
        expect(Capybara.string(mail.html_part.body.decoded)).to have_text(oauth_line)
      end

      it "keeps OmniAuth sign-up closed to the admitted person" do
        configure_invite_only_signup
        operator = create(:user, :operator)
        hopeful_request.admit!(by: operator)
        OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
          provider: "google", uid: "admitted-uid",
          info: { email: "hopeful@example.com", first_name: "Hope", last_name: "Ful", email_verified: true },
          credentials: { token: "tok", refresh_token: "rtok", expires_at: 1.hour.from_now.to_i }
        )

        expect {
          get "/auth/google_oauth2/callback"
        }.not_to change(User, :count)

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to include(I18n.t("registrations.closed.oauth_blocked"))
      end
    end

    describe "POST decline" do
      it "declines and sends no mail" do
        configure_invite_only_signup
        signed_in_operator
        access_request = hopeful_request

        expect {
          post operations_access_request_decline_path(access_request)
        }.not_to have_enqueued_mail(MagicLinkMailer, :registration_link)

        expect(access_request.reload.declined_at).to be_present
        expect(response).to redirect_to(operations_access_requests_path)
        expect(flash[:notice]).to eq(I18n.t("operations.access_requests.declines.create.success"))
      end

      it "leaves an admitted request admitted" do
        configure_invite_only_signup
        operator = signed_in_operator
        access_request = hopeful_request
        access_request.admit!(by: operator)

        post operations_access_request_decline_path(access_request)

        expect(access_request.reload).to have_attributes(declined_at: nil, admitted_by: operator)
        expect(flash[:alert]).to eq(I18n.t("operations.access_requests.declines.create.already_decided"))
      end
    end
  end
end
