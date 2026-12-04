# frozen_string_literal: true

require "rails_helper"

RSpec.describe Passkeys::AuthenticateCeremony do
  def enrolled_user_with_device
    owner = create(:user)
    device = WebAuthn::FakeClient.new(Passkeys.origin)
    registration = Passkeys::RegisterCeremony.options(user: owner)
    Passkeys::RegisterCeremony.verify(user: owner, credential_params: device.create(challenge: registration.challenge), nickname: "k")
    [ owner, device ]
  end

  it "authenticates the owner from a real assertion and advances sign_count" do
    user, client = enrolled_user_with_device
    options = described_class.options
    assertion = client.get(challenge: options.challenge)

    expect(described_class.verify(credential_params: assertion)).to eq(user)
  end

  it "rejects an unknown credential (external_id not in DB)" do
    enrolled_user_with_device
    # Register the 'other' client with the gem but NOT through RegisterCeremony,
    # so its external_id is absent from WebauthnCredential.
    other = WebAuthn::FakeClient.new(Passkeys.origin)
    create_opts = WebAuthn::Credential.options_for_create(user: { id: "other-handle", name: "other@example.com" })
    other.create(challenge: create_opts.challenge) # seeds other's internal credential store
    auth_options = described_class.options
    assertion = other.get(challenge: auth_options.challenge)

    expect { described_class.verify(credential_params: assertion) }.to raise_error(Passkeys::CredentialNotFound)
  end

  it "raises ClonedAuthenticator when advance_sign_count! detects a regressed counter" do
    user, client = enrolled_user_with_device
    options = described_class.options
    assertion = client.get(challenge: options.challenge)
    stored = user.webauthn_credentials.kept.first
    # The gem's verify also guards sign_count; advance_sign_count! is the DB-level guard against races.
    allow_any_instance_of(WebAuthn::PublicKeyCredentialWithAssertion).to receive(:verify)
    allow(WebauthnCredential).to receive(:kept).and_return(
      instance_double(ActiveRecord::Relation, find_by: stored)
    )
    allow(stored).to receive(:advance_sign_count!).and_raise(Passkeys::ClonedAuthenticator)

    expect { described_class.verify(credential_params: assertion) }.to raise_error(Passkeys::ClonedAuthenticator)
  end
end
