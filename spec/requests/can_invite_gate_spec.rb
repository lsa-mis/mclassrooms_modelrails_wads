require "rails_helper"
require "rake"

# D5's deliverable is the WRITER INVENTORY, not just the predicate: every path
# that stamps `authentications.verified_at` is asserted against here, so a new
# writer that skips the round trip fails this file rather than silently
# widening who may send invitations.
RSpec.describe "User#can_invite? — verified_at writer inventory", type: :request do
  def user_without_authentications
    create(:user, :no_authentications, password: "SecureP@ssw0rd123!")
  end

  describe "writers that legitimately prove the address" do
    it "email round-trip: Authentication#verify! satisfies the gate" do
      user = user_without_authentications
      auth = user.authentications.create!(provider: "email")
      expect(user.reload.can_invite?).to be(false)

      auth.verify!

      expect(user.reload.can_invite?).to be(true)
    end

    it "provider-vouched OAuth: a verified oauth authentication satisfies the gate" do
      user = user_without_authentications
      user.authentications.create!(provider: "google", uid: "g-1",
                                   email: user.email_address, verified_at: Time.current)

      expect(user.reload.can_invite?).to be(true)
    end

    # An operator vouching for an address they typed on the command line —
    # `rails operators:grant`, the :shared seed's reasoning for its bootstrap
    # owner. The task creates the row; it never converts a pending one.
    it "operator vouching: operators:grant creates a verified email authentication" do
      user = user_without_authentications
      RakeTasks.load_once
      Rake::Task["operators:grant"].reenable
      Rake::Task["operators:grant"].invoke(user.email_address)

      expect(user.authentications.email.sole.verified_at).to be_present
      expect(user.reload.can_invite?).to be(true)
    end
  end

  describe "writers that prove nothing about the address" do
    # Setting a password demonstrates control of the SESSION, not of the
    # mailbox. Stamping verified_at here let password-set alone satisfy the
    # invite gate without any email round trip.
    it "setting a password does not mark the address verified" do
      user = user_without_authentications
      sign_in(user)
      user.update!(password_digest: nil)

      post settings_password_path, params: {
        user: { password: "An0ther-Passw0rd!", password_confirmation: "An0ther-Passw0rd!" }
      }

      auth = user.authentications.email.sole
      expect(auth.verified_at).to be_nil
      expect(auth).to be_pending
    end

    it "setting a password does not satisfy the invite gate" do
      user = user_without_authentications
      sign_in(user)
      user.update!(password_digest: nil)

      post settings_password_path, params: {
        user: { password: "An0ther-Passw0rd!", password_confirmation: "An0ther-Passw0rd!" }
      }

      expect(user.reload.can_invite?).to be(false)
    end
  end

  # The gate at the surfaces, not just the predicate. ALL FOUR invitation
  # create paths include InvitationSending — including onboarding.
  #
  # Onboarding is safe to gate because every production path to a session
  # arrives with a verified authentication: verified OAuth stamps on both its
  # link and signup branches; magic-link registration stamps; password and
  # passkey sign-in are only reachable by someone who registered through one of
  # those; and UNVERIFIED OAuth does not sign the user in at all — OauthLink
  # returns :unverified_pending and the controller redirects to sign-in with a
  # "check your email" notice. There is no way to reach onboarding unverified.
  describe "the gate on an invitation surface" do
    def signed_in_sender_with_workspace
      user = user_without_authentications
      workspace = create(:workspace)
      sign_in_as_owner_of(workspace, user: user)
      [ user, workspace ]
    end

    it "refuses to send and says why when the sender is unverified" do
      user, workspace = signed_in_sender_with_workspace

      expect {
        post workspace_invitations_path(workspace),
             params: { invitation: { emails: "someone@example.test",
                                     role_id: Role.system_default!("member").id } }
      }.not_to change(Invitation, :count)

      expect(flash[:alert]).to eq(I18n.t("invitations.unverified_sender"))
    end

    it "says why on a Turbo Stream submit too" do
      user, workspace = signed_in_sender_with_workspace

      post workspace_invitations_path(workspace),
           params: { invitation: { emails: "someone@example.test", role_id: Role.system_default!("member").id } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(flash[:alert]).to eq(I18n.t("invitations.unverified_sender"))
    end
  end

  describe "the gate on onboarding, the fourth surface" do
    it "refuses invitations from an unverified sender during first-run too" do
      allow(TenancyConfig).to receive(:onboarding).and_return(:none)
      unverified = create(:user, :unverified_email, :with_zero_workspaces)
      workspace = create(:workspace)
      create(:project, workspace: workspace)
      sign_in_as_owner_of(workspace, user: unverified)

      expect {
        post onboarding_team_path,
             params: { invitation: { emails: "someone@example.test",
                                     role_id: Role.system_default!("member").id } }
      }.not_to change(Invitation, :count)

      expect(flash[:alert]).to eq(I18n.t("invitations.unverified_sender"))
    end
  end

  describe "a user with no authentication at all" do
    it "cannot invite" do
      user = user_without_authentications
      expect(user.can_invite?).to be(false)
    end
  end
end
