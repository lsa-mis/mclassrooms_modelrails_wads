require "rails_helper"

RSpec.describe "Invitation Declines", type: :request do
  describe "GET /invitations/:token/decline" do
    it "shows the decline page" do
      invitation = create(:invitation)

      get decline_invitation_path(token: invitation.token)

      expect(response).to have_http_status(:ok)
    end

    it "renders the decline confirm on the consolidated outline-danger button (#766)" do
      invitation = create(:invitation)

      get decline_invitation_path(token: invitation.token)

      html = Capybara.string(response.body)
      expect(html).to have_css("button.btn-outline-danger[type='submit']",
                               text: I18n.t("invitation_declines.show.confirm"))
    end

    it "shows error for invalid token" do
      get decline_invitation_path(token: "invalid")

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("invitation_declines.invalid"))
    end
  end

  describe "POST /invitations/:token/decline" do
    it "declines the invitation" do
      invitation = create(:invitation)

      post decline_invitation_path(token: invitation.token)

      expect(invitation.reload).to be_declined
    end

    # Shared filter, same rationale as the accepts spec.
    it "shows error for invalid token" do
      post decline_invitation_path(token: "invalid")

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("invitation_declines.invalid"))
    end

    it "redirects to root and confirms the decline" do
      invitation = create(:invitation)

      post decline_invitation_path(token: invitation.token)

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(I18n.t("invitation_declines.create.success"))
    end

    it "rate limits via the cache counter" do
      invitation = create(:invitation)
      allow(Rails.cache).to receive(:increment).and_return(11)

      post decline_invitation_path(token: invitation.token)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("invitation_declines.create.rate_limited"))
    end
  end
end
