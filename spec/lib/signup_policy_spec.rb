require "rails_helper"

RSpec.describe SignupPolicy do
  def open_join_link
    permit_open_join_links
    workspace = create(:workspace, personal: false, join_policy: "open_link")
    create(:workspace_join_link, workspace: workspace, created_by: create(:user))
  end

  describe ".allows_signup?" do
    context "when SIGNUP_MODE is :open" do
      it "returns true with no token" do
        stub_signup_mode(:open)

        expect(SignupPolicy.allows_signup?(invitation_token: nil)).to be true
      end

      it "returns true with a blank token" do
        stub_signup_mode(:open)

        expect(SignupPolicy.allows_signup?(invitation_token: "")).to be true
      end

      it "returns true even when the token does not match any invitation" do
        stub_signup_mode(:open)

        expect(SignupPolicy.allows_signup?(invitation_token: "nonsense")).to be true
      end
    end

    context "when SIGNUP_MODE is :invite_only" do
      it "returns false with no token" do
        stub_signup_mode(:invite_only)

        expect(SignupPolicy.allows_signup?(invitation_token: nil)).to be false
      end

      it "returns false with a blank token" do
        stub_signup_mode(:invite_only)

        expect(SignupPolicy.allows_signup?(invitation_token: "")).to be false
      end

      it "returns false with a non-matching token string" do
        stub_signup_mode(:invite_only)

        expect(SignupPolicy.allows_signup?(invitation_token: "garbage")).to be false
      end

      it "returns false for an expired invitation token" do
        stub_signup_mode(:invite_only)
        invitation = create(:invitation, :expired)

        expect(SignupPolicy.allows_signup?(invitation_token: invitation.token)).to be false
      end

      it "returns false for an already-accepted invitation" do
        stub_signup_mode(:invite_only)
        invitation = create(:invitation, :accepted)

        expect(SignupPolicy.allows_signup?(invitation_token: invitation.token)).to be false
      end

      it "returns false for a declined invitation" do
        stub_signup_mode(:invite_only)
        invitation = create(:invitation, :declined)

        expect(SignupPolicy.allows_signup?(invitation_token: invitation.token)).to be false
      end

      it "returns false for a revoked invitation" do
        stub_signup_mode(:invite_only)
        invitation = create(:invitation, :revoked)

        expect(SignupPolicy.allows_signup?(invitation_token: invitation.token)).to be false
      end

      it "returns true for a valid pending invitation token" do
        stub_signup_mode(:invite_only)
        invitation = create(:invitation)

        expect(SignupPolicy.allows_signup?(invitation_token: invitation.token)).to be true
      end
    end
  end

  # The join-link OR-branch is private to allows_signup?, so these go through the public gate
  # with the mode held closed: the join_token alone decides.
  describe "the workspace join-link branch of .allows_signup?" do
    it "opens the gate for an active link of an open-join workspace" do
      stub_signup_mode(:invite_only)
      link = open_join_link

      expect(SignupPolicy.allows_signup?(join_token: link.plaintext_token)).to be true
    end

    it "keeps the gate closed for a nil token" do
      stub_signup_mode(:invite_only)
      permit_open_join_links

      expect(SignupPolicy.allows_signup?(join_token: nil)).to be false
    end

    it "keeps the gate closed for a blank token" do
      stub_signup_mode(:invite_only)
      permit_open_join_links

      expect(SignupPolicy.allows_signup?(join_token: "")).to be false
    end

    it "keeps the gate closed for an unknown token" do
      stub_signup_mode(:invite_only)
      permit_open_join_links

      expect(SignupPolicy.allows_signup?(join_token: "does-not-exist")).to be false
    end

    it "keeps the gate closed for a revoked link" do
      stub_signup_mode(:invite_only)
      link = open_join_link
      link.revoke!

      expect(SignupPolicy.allows_signup?(join_token: link.plaintext_token)).to be false
    end

    it "keeps the gate closed when the workspace's policy isn't open_link" do
      stub_signup_mode(:invite_only)
      link = open_join_link
      link.workspace.update!(join_policy: "invite")

      expect(SignupPolicy.allows_signup?(join_token: link.plaintext_token)).to be false
    end

    it "keeps the gate closed when the instance allowlist excludes :open_link" do
      stub_signup_mode(:invite_only)
      link = open_join_link
      allow(Rails.configuration.x.signup).to receive(:permitted_join_strategies).and_return(%i[invite])

      expect(SignupPolicy.allows_signup?(join_token: link.plaintext_token)).to be false
    end
  end

  describe "the access-request branch of .allows_signup?" do
    it "opens the gate for an admitted address" do
      stub_signup_mode(:invite_only)
      stub_access_requests
      create(:access_request, email_address: "admitted@example.com", admitted_at: Time.current)

      expect(SignupPolicy.allows_signup?(email: "admitted@example.com")).to be true
    end

    it "keeps the gate closed for a pending request" do
      stub_signup_mode(:invite_only)
      stub_access_requests
      create(:access_request, email_address: "admitted@example.com")

      expect(SignupPolicy.allows_signup?(email: "admitted@example.com")).to be false
    end

    it "keeps the gate closed for a declined request" do
      stub_signup_mode(:invite_only)
      stub_access_requests
      create(:access_request, email_address: "admitted@example.com", declined_at: Time.current)

      expect(SignupPolicy.allows_signup?(email: "admitted@example.com")).to be false
    end

    it "keeps the gate closed when no email is given" do
      stub_signup_mode(:invite_only)
      stub_access_requests
      create(:access_request, email_address: "admitted@example.com", admitted_at: Time.current)

      expect(SignupPolicy.allows_signup?(email: nil)).to be false
    end
  end

  describe ".allows_signup? with join_token: kwarg (Reshape 2b)" do
    it "opens the gate when a valid open-link join_token is supplied" do
      stub_signup_mode(:invite_only)
      link = open_join_link

      expect(SignupPolicy.allows_signup?(join_token: link.plaintext_token)).to be true
    end

    it "keeps the gate closed for an unknown join_token" do
      stub_signup_mode(:invite_only)
      permit_open_join_links

      expect(SignupPolicy.allows_signup?(join_token: "nope")).to be false
    end

    it "opens the gate via the invitation_token: kwarg (invitation path)" do
      stub_signup_mode(:invite_only)
      permit_open_join_links
      invitation = create(:invitation)

      expect(SignupPolicy.allows_signup?(invitation_token: invitation.token)).to be true
    end

    it "opens the gate on a valid invitation_token alone (composable)" do
      stub_signup_mode(:invite_only)
      permit_open_join_links
      invitation = create(:invitation)

      expect(SignupPolicy.allows_signup?(invitation_token: invitation.token, join_token: nil)).to be true
    end

    it "opens the gate on a valid join_token alone (composable)" do
      stub_signup_mode(:invite_only)
      link = open_join_link

      expect(SignupPolicy.allows_signup?(invitation_token: nil, join_token: link.plaintext_token)).to be true
    end
  end
end
