require "rails_helper"

RSpec.describe "Email Verification Resends", type: :request do
  def sign_in_unverified_user
    user = create(:user, :unverified_email)
    sign_in(user)
    user
  end

  describe "unauthenticated access" do
    it "redirects POST /email_verification_resend to sign in" do
      post email_verification_resend_path

      expect(response).to redirect_to(new_session_path)
    end
  end

  context "authenticated" do
    describe "POST /email_verification_resend" do
      it "sends a new verification email" do
        sign_in_unverified_user

        expect {
          post email_verification_resend_path
        }.to have_enqueued_mail(AuthenticationMailer, :verification_email)

        expect(response).to redirect_to(new_email_verification_path)
        expect(flash[:notice]).to eq(I18n.t("email_verification_resends.create.success"))
      end

      it "says it was rate limited once the limit is exceeded, and sends nothing" do
        sign_in_unverified_user
        allow(Rails.cache).to receive(:increment).and_return(6)

        expect { post email_verification_resend_path }.not_to have_enqueued_mail
        expect(response).to redirect_to(new_email_verification_path)
        expect(flash[:alert]).to eq(I18n.t("email_verification_resends.create.rate_limited"))
      end

      describe "POST when user has no email authentication" do
        it "redirects with alert" do
          user = sign_in_unverified_user
          user.authentications.destroy_all

          post email_verification_resend_path

          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq(I18n.t("email_verification_resends.create.no_email_auth"))
        end
      end

      context "already verified" do
        it "redirects with notice" do
          user = sign_in_unverified_user
          user.authentications.email.sole.verify!

          post email_verification_resend_path

          expect(flash[:notice]).to eq(I18n.t("email_verification_resends.create.already_verified"))
        end
      end
    end
  end
end
