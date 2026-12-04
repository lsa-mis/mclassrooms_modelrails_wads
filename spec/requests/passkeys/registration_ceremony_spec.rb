# frozen_string_literal: true

require "rails_helper"

# A WebAuthn ceremony is two creates on two nouns (#1007): the challenge, then the credential it earns.
RSpec.describe "Passkeys registration ceremony", type: :request do
  def signed_in_enrolling_user
    user = create(:user)
    sign_in(user)
    user
  end

  def fake_client = WebAuthn::FakeClient.new(Passkeys.origin)

  def post_credential(credential)
    post passkeys_registration_credential_path,
         params: credential.merge(nickname: "My Key").to_json,
         headers: { "CONTENT_TYPE" => "application/json" }
  end

  def credential_for_new_challenge(client)
    post passkeys_registration_challenge_path
    challenge = WebauthnChallenge.where(purpose: "registration").last.challenge
    client.create(challenge: challenge)
  end

  describe "unauthenticated access" do
    it "redirects POST /passkeys/registration/options to sign in" do
      post passkeys_registration_challenge_path

      expect(response).to redirect_to(new_session_path)
    end
  end

  context "authenticated" do
    describe "POST /passkeys/registration/challenge" do
      it "returns creation options with a challenge" do
        signed_in_enrolling_user

        post passkeys_registration_challenge_path

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body["challenge"]).to be_present
        expect(body["user"]).to be_present
      end
    end

    describe "reauthentication gate is hard-wired" do
      # Enrollment mints a durable, phishing-resistant credential and (unlike a
      # password change) revokes nothing — so it stays gated even when a fork
      # turns reauth off. Decision: 2026-08-12 reauth-defaults panel.
      around do |example|
        original = Rails.configuration.x.session.reauth_enabled
        Rails.configuration.x.session.reauth_enabled = false
        example.run
      ensure
        Rails.configuration.x.session.reauth_enabled = original
      end

      it "still requires a fresh factor for enrollment when reauth_enabled is false" do
        user = signed_in_enrolling_user
        user.sessions.last.update!(reauthenticated_at: 20.minutes.ago)

        post passkeys_registration_challenge_path, headers: { "ACCEPT" => "application/json" }

        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body["reauth_required"]).to be(true)
      end

      it "allows enrollment within the reauth window even with the flag off" do
        signed_in_enrolling_user

        post passkeys_registration_challenge_path

        expect(response).to have_http_status(:ok)
      end

      # C7: storing the return path tolerates a bad referer (URI parse), but a
      # modifier `rescue nil` was swallowing EVERY error class — a typo in
      # that method would vanish silently. Anything else must surface.
      it "does not swallow unexpected errors while storing the return path" do
        user = signed_in_enrolling_user
        user.sessions.last.update!(reauthenticated_at: 20.minutes.ago)
        referer = "http://www.example.com/settings/profile"
        allow(URI).to receive(:parse).and_wrap_original do |parse, uri, *rest|
          raise NoMethodError, "boom" if uri == referer

          parse.call(uri, *rest)
        end

        expect {
          post passkeys_registration_challenge_path, headers: { "ACCEPT" => "application/json", "REFERER" => referer }
        }.to raise_error(NoMethodError, /boom/)
      end
    end

    describe "POST /passkeys/registration/credential" do
      it "notifies the account that a passkey was added" do
        signed_in_enrolling_user
        credential = credential_for_new_challenge(fake_client)

        expect {
          post_credential(credential)
        }.to change { Noticed::Event.where(type: "PasskeyAddedNotifier").count }.by(1)
      end

      it "does not notify when verification fails (replayed credential)" do
        signed_in_enrolling_user
        credential = credential_for_new_challenge(fake_client)
        post_credential(credential)

        expect {
          post_credential(credential)
        }.not_to change { Noticed::Event.where(type: "PasskeyAddedNotifier").count }

        expect(response).to have_http_status(:unprocessable_content)
      end

      it "creates a passkey and returns 201" do
        user = signed_in_enrolling_user
        credential = credential_for_new_challenge(fake_client)

        expect {
          post_credential(credential)
        }.to change { user.webauthn_credentials.count }.by(1)

        expect(response).to have_http_status(:created)
      end

      it "returns 422 for a replayed credential (consumed challenge)" do
        signed_in_enrolling_user
        credential = credential_for_new_challenge(fake_client)
        post_credential(credential)
        expect(response).to have_http_status(:created)

        post_credential(credential)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["error"]).to be_present
      end

      it "returns 422 for a malformed/unverifiable credential payload" do
        # Exercises the Passkeys::Error / ArgumentError → 422 path for any
        # ceremony failure (bad base64, invalid attestation, etc.)
        signed_in_enrolling_user
        post passkeys_registration_challenge_path

        post passkeys_registration_credential_path,
             params: { id: "bad", rawId: "bad", type: "public-key",
                       response: { clientDataJSON: "notbase64!", attestationObject: "notbase64!" } }.to_json,
             headers: { "CONTENT_TYPE" => "application/json" }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["error"]).to be_present
      end

      it "returns 422 for a CredentialAlreadyRegistered error" do
        user = signed_in_enrolling_user
        client = fake_client
        # Register the credential once via the direct ceremony so the DB row exists
        register_passkey_for(user, client, nickname: "existing")
        # Now stub the ceremony to simulate the duplicate error path through the endpoint
        allow(Passkeys::RegisterCeremony).to receive(:verify).and_raise(Passkeys::CredentialAlreadyRegistered)
        post passkeys_registration_challenge_path

        post passkeys_registration_credential_path,
             params: { nickname: "dup" }.to_json,
             headers: { "CONTENT_TYPE" => "application/json" }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["error"]).to be_present
      end
    end
  end
end
