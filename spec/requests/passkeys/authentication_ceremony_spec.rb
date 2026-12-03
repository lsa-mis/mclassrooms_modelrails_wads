# frozen_string_literal: true

require "rails_helper"

# A WebAuthn ceremony is two creates on two nouns (#1007): the challenge, then the session it earns.
RSpec.describe "Passkeys authentication ceremony", type: :request do
  describe "POST /passkeys/authentication/challenge" do
    it "returns challenge options" do
      post passkeys_authentication_challenge_path

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["challenge"]).to be_present
    end
  end

  describe "POST /passkeys/authentication/session" do
    it "signs the user in from a valid assertion" do
      _user, client = user_with_passkey
      post passkeys_authentication_challenge_path
      challenge = WebauthnChallenge.where(purpose: "authentication").last.challenge
      assertion = client.get(challenge: challenge)

      post passkeys_authentication_session_path, params: assertion.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(cookies[:session_id]).to be_present
      expect(response.parsed_body["redirect_to"]).to be_present
    end

    it "returns 403 JSON with the suspended message for a suspended user" do
      user, client = user_with_passkey
      user.update!(suspended_at: Time.current)
      post passkeys_authentication_challenge_path
      challenge = WebauthnChallenge.where(purpose: "authentication").last.challenge
      assertion = client.get(challenge: challenge)

      # Accept: application/json, same as webauthn_controller.js's #post — the
      # shared rescue_from handler content-negotiates, unlike this controller's
      # own rescues, which render JSON unconditionally.
      post passkeys_authentication_session_path, params: assertion.to_json,
           headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq(I18n.t("sessions.create.suspended"))
    end

    it "returns 422 for an unknown credential" do
      _user, client = user_with_passkey
      post passkeys_authentication_challenge_path
      challenge = WebauthnChallenge.where(purpose: "authentication").last.challenge
      assertion = client.get(challenge: challenge)
      WebauthnCredential.delete_all # no stored credential matches the assertion's external_id

      post passkeys_authentication_session_path, params: assertion.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to be_present
    end

    it "returns 422 for a replayed assertion (consumed challenge)" do
      _user, client = user_with_passkey
      post passkeys_authentication_challenge_path
      challenge = WebauthnChallenge.where(purpose: "authentication").last.challenge
      assertion = client.get(challenge: challenge)

      # First request consumes the challenge
      post passkeys_authentication_session_path, params: assertion.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }
      expect(response).to have_http_status(:ok)

      # Replay the same assertion — challenge already consumed
      post passkeys_authentication_session_path, params: assertion.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "returns 422 for a bad credential payload (VerificationFailed)" do
      user_with_passkey
      post passkeys_authentication_challenge_path

      # Post a structurally invalid credential JSON — the gem will raise WebAuthn::Error
      # which the ceremony wraps as Passkeys::VerificationFailed
      post passkeys_authentication_session_path,
           params: { id: "not-a-real-credential", rawId: "bogus", type: "public-key",
                     response: { clientDataJSON: "bad", authenticatorData: "bad", signature: "bad" } }.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "returns 429 after exceeding the rate limit (11th request)" do
      user_with_passkey
      # ActionController rate limiting uses Rails.cache.increment to count hits.
      # Stub it to return a count above the 10-request threshold so the limiter
      # fires without needing a real persistent cache in the test environment.
      call_count = 0
      allow(Rails.cache).to receive(:increment) do
        call_count += 1
        call_count
      end
      bad_payload = { id: "x", rawId: "x", type: "public-key",
                      response: { clientDataJSON: "x", authenticatorData: "x", signature: "x" } }.to_json
      headers = { "CONTENT_TYPE" => "application/json" }
      10.times { post passkeys_authentication_session_path, params: bad_payload, headers: headers }

      post passkeys_authentication_session_path, params: bad_payload, headers: headers

      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body["error"]).to be_present
    end
  end
end
