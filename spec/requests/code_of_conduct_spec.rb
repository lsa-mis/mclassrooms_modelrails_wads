require "rails_helper"

RSpec.describe "The code of conduct", type: :request do
  def require_code_of_conduct
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
  end

  def signed_in_member(**attributes)
    member = create(:user, **attributes)
    sign_in(member)
    member
  end

  def words_revised_on
    User.code_of_conduct_revised_on
  end

  def agree_label
    I18n.t("code_of_conducts.show.agree")
  end

  describe "the page" do
    it "does not exist for a visitor while the setting is off" do
      get code_of_conduct_path

      expect(response).to have_http_status(:not_found)
    end

    it "does not exist, and records nothing, while the setting is off" do
      member = signed_in_member

      get code_of_conduct_path
      expect(response).to have_http_status(:not_found)

      patch code_of_conduct_path
      expect(response).to have_http_status(:not_found)
      expect(member.reload.code_of_conduct_accepted_at).to be_nil
    end

    it "shows the words to a visitor who isn't signed in, with nothing to press" do
      require_code_of_conduct

      get code_of_conduct_path

      expect(response).to have_http_status(:ok)
      page = Capybara.string(response.body)
      expect(page).to have_text(I18n.t("code_of_conduct.expected.heading"))
      expect(page).to have_no_button(agree_label)
      expect(page).to have_no_button(I18n.t("code_of_conducts.show.sign_out"))
    end

    it "is linked from the footer, so anyone can read it again" do
      require_code_of_conduct

      get new_session_path

      footer = Capybara.string(response.body).find("footer")
      expect(footer).to have_link(I18n.t("code_of_conducts.show.title"), href: code_of_conduct_path)
    end

    it "is not linked from the footer while the setting is off" do
      get new_session_path

      footer = Capybara.string(response.body).find("footer")
      expect(footer).to have_no_link(I18n.t("code_of_conducts.show.title"))
    end

    it "does not let a visitor agree" do
      require_code_of_conduct

      patch code_of_conduct_path

      expect(response).to redirect_to(new_session_path)
    end

    it "shows the words, when they were last revised, and a button to agree" do
      require_code_of_conduct
      signed_in_member

      get code_of_conduct_path

      page = Capybara.string(response.body)
      expect(page).to have_text(I18n.t("code_of_conduct.expected.heading"))
      expect(page).to have_text(I18n.l(words_revised_on, format: :long))
      expect(page).to have_button(agree_label)
      expect(page).to have_button(I18n.t("code_of_conducts.show.sign_out"))
    end

    it "puts the app's name and its own nouns into the words" do
      require_code_of_conduct
      signed_in_member

      get code_of_conduct_path

      page = Capybara.string(response.body)
      app_name = I18n.t("application.name")
      expect(page).to have_text(I18n.t("code_of_conduct.intro", app_name:))
      expect(page).to have_text(I18n.t("code_of_conduct.consequences.scope", app_name:, workspace: Vocabulary.tokens[:workspace]))
    end

    it "leaves out the app's navigation and banners until they agree, since none of it would work" do
      require_code_of_conduct
      signed_in_member

      get code_of_conduct_path

      expect(Capybara.string(response.body)).to have_no_button(I18n.t("navigation.sign_out"), exact: true)
    end

    it "reads a revised date a fork wrote without quotes" do
      require_code_of_conduct
      allow(I18n).to receive(:t).and_call_original
      allow(I18n).to receive(:t).with("code_of_conduct.revised_on").and_return(Date.new(2026, 12, 15))
      member = signed_in_member(code_of_conduct_accepted_at: Time.utc(2026, 12, 14))

      get code_of_conduct_path

      expect(response).to have_http_status(:ok)
      expect(member.accepted_code_of_conduct?).to be(false)
    end

    it "loads for someone who hasn't finished onboarding" do
      require_code_of_conduct
      allow(TenancyConfig).to receive(:none?).and_return(true)
      signed_in_member(onboarded_at: nil)

      get code_of_conduct_path

      expect(response).to have_http_status(:ok)
    end
  end

  describe "agreeing" do
    it "records when, and goes on to the person's usual home with a thank-you" do
      require_code_of_conduct
      member = signed_in_member

      freeze_time do
        patch code_of_conduct_path

        expect(member.reload.code_of_conduct_accepted_at).to eq(Time.current)
      end
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(I18n.t("code_of_conducts.update.agreed"))
    end

    it "keeps the first date when someone agrees twice" do
      require_code_of_conduct
      first = words_revised_on.in_time_zone + 1.day
      member = signed_in_member(code_of_conduct_accepted_at: first)

      patch code_of_conduct_path

      expect(member.reload.code_of_conduct_accepted_at).to eq(first)
    end

    it "shows the words without the button to someone who has agreed" do
      require_code_of_conduct
      signed_in_member(code_of_conduct_accepted_at: words_revised_on.in_time_zone)

      get code_of_conduct_path

      page = Capybara.string(response.body)
      expect(page).to have_text(I18n.t("code_of_conduct.expected.heading"))
      expect(page).to have_no_button(agree_label)
    end

    it "asks again once the words have been revised since" do
      require_code_of_conduct
      member = signed_in_member(code_of_conduct_accepted_at: words_revised_on.in_time_zone - 1.day)

      get code_of_conduct_path

      expect(Capybara.string(response.body)).to have_button(agree_label)
      expect(member.accepted_code_of_conduct?).to be(false)
    end
  end

  describe "the gate" do
    it "lets everyone through while the setting is off" do
      signed_in_member

      get edit_settings_profile_path

      expect(response).to have_http_status(:ok)
    end

    it "sends someone who hasn't agreed to the page" do
      require_code_of_conduct
      signed_in_member

      get edit_settings_profile_path

      expect(response).to redirect_to(code_of_conduct_path)
    end

    it "sends a form submission there too, without acting on it" do
      require_code_of_conduct
      member = signed_in_member
      first_name = member.first_name

      patch settings_profile_path, params: { user: { first_name: "Changed" } }, as: :turbo_stream

      expect(response).to redirect_to(code_of_conduct_path)
      expect(response).to have_http_status(:see_other)
      expect(member.reload.first_name).to eq(first_name)
    end

    it "refuses a request that isn't for a page, without acting on it" do
      require_code_of_conduct
      member = signed_in_member
      first_name = member.first_name

      patch settings_profile_path, params: { user: { first_name: "Changed" } }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(member.reload.first_name).to eq(first_name)
    end

    it "covers actions open to visitors, such as joining through a link, once someone is signed in" do
      require_code_of_conduct
      permit_open_join_links
      workspace = create(:workspace, :open_link)
      link = create(:workspace_join_link, workspace:, created_by: create(:membership, :owner, workspace:).user)
      member = signed_in_member

      post workspace_join_path(workspace, token: link.plaintext_token)

      expect(response).to redirect_to(code_of_conduct_path)
      expect(workspace.memberships.where(user: member)).to be_empty
    end

    it "covers the operations area, which the onboarding gate leaves alone" do
      require_code_of_conduct
      sign_in(create(:user, :operator))

      get operations_root_path

      expect(response).to redirect_to(code_of_conduct_path)
    end

    it "comes before onboarding for someone who has done neither" do
      require_code_of_conduct
      allow(TenancyConfig).to receive(:none?).and_return(true)
      signed_in_member(onboarded_at: nil)

      get edit_settings_profile_path

      expect(response).to redirect_to(code_of_conduct_path)
    end

    it "still lets them sign out" do
      require_code_of_conduct
      signed_in_member

      delete session_path

      expect(response).to redirect_to(new_session_path)
    end

    it "lets them ask for a fresh email confirmation, as the banner on the page offers" do
      require_code_of_conduct
      member = create(:user, :unverified_email)
      sign_in(member)

      get new_email_verification_path
      expect(response).to have_http_status(:ok)

      post email_verification_resend_path
      expect(response).to redirect_to(new_email_verification_path)
    end

    it "lets them confirm their email address from the emailed link" do
      require_code_of_conduct
      member = create(:user, :unverified_email)
      sign_in(member)
      address = member.authentications.email.first
      token = address.generate_token_for(:email_verification)

      get email_verification_path(token: token)
      expect(response).to have_http_status(:ok)

      post email_verification_path(token: token)
      expect(address.reload).to be_verified
    end

    it "lets them through once they agree" do
      require_code_of_conduct
      signed_in_member
      patch code_of_conduct_path

      get edit_settings_profile_path

      expect(response).to have_http_status(:ok)
    end

    it "stops them again once the words have been revised since" do
      require_code_of_conduct
      signed_in_member(code_of_conduct_accepted_at: words_revised_on.in_time_zone - 1.day)

      get edit_settings_profile_path

      expect(response).to redirect_to(code_of_conduct_path)
    end

    it "leaves a visitor who isn't signed in alone" do
      require_code_of_conduct

      get new_session_path

      expect(response).to have_http_status(:ok)
    end
  end
end
