require "rails_helper"

RSpec.describe "Account Email Confirmations", type: :request do
  def signed_in_user_changing_email
    sign_in_new_user.tap do |user|
      User::EmailChange.new(user).initiate!("new@example.com")
      user.reload
    end
  end

  describe "GET /account/email_confirmation" do
    context "with valid token" do
      it "updates the email address" do
        user = signed_in_user_changing_email

        get settings_email_confirmation_path(token: user.pending_email_token)

        expect(user.reload.email_address).to eq("new@example.com")
      end

      it "redirects with success notice" do
        user = signed_in_user_changing_email

        get settings_email_confirmation_path(token: user.pending_email_token)

        expect(response).to redirect_to(edit_settings_profile_path)
      end

      it "clears pending email" do
        user = signed_in_user_changing_email

        get settings_email_confirmation_path(token: user.pending_email_token)

        user.reload
        expect(user.pending_email).to be_nil
        expect(user.pending_email_token).to be_nil
      end
    end

    context "with expired token" do
      it "rejects and redirects with alert" do
        user = signed_in_user_changing_email
        user.update!(pending_email_sent_at: 25.hours.ago)
        user.reload

        get settings_email_confirmation_path(token: user.pending_email_token)

        expect(response).to redirect_to(edit_settings_profile_path)
        expect(user.reload.email_address).not_to eq("new@example.com")
      end
    end

    context "with invalid token" do
      it "rejects and redirects with alert" do
        sign_in_new_user

        get settings_email_confirmation_path(token: "invalid-token")

        expect(response).to redirect_to(edit_settings_profile_path)
      end
    end

    context "with no token" do
      it "rejects and redirects" do
        sign_in_new_user

        get settings_email_confirmation_path

        expect(response).to redirect_to(edit_settings_profile_path)
      end
    end
  end

  describe "DELETE /account/email_confirmation" do
    it "clears pending email" do
      user = signed_in_user_changing_email

      delete settings_email_confirmation_path

      expect(user.reload.pending_email).to be_nil
    end

    it "redirects with notice" do
      signed_in_user_changing_email

      delete settings_email_confirmation_path

      expect(response).to redirect_to(edit_settings_profile_path)
    end
  end
end
