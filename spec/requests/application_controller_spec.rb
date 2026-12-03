require "rails_helper"

RSpec.describe ApplicationController, type: :controller do
  controller(ApplicationController) do
    allow_unauthenticated_access only: [ :index ]

    def index
      signups_open?
      signups_open?
      render plain: "ok"
    end
  end

  describe "#signups_open?" do
    context "in :invite_only mode with no token (returns false)" do
      it "memoizes the result and calls SignupPolicy at most once per request" do
        stub_signup_mode(:invite_only)
        allow(SignupPolicy).to receive(:allows_signup?).and_call_original

        get :index

        expect(SignupPolicy).to have_received(:allows_signup?).once
      end
    end

    context "in :invite_only mode with valid token (returns true)" do
      it "memoizes the result and calls SignupPolicy at most once per request" do
        invitation = create(:invitation)
        stub_signup_mode(:invite_only)
        request.session[:pending_invitation_token] = invitation.token
        allow(SignupPolicy).to receive(:allows_signup?).and_call_original

        get :index

        expect(SignupPolicy).to have_received(:allows_signup?).once
      end
    end
  end
end
