require "rails_helper"

RSpec.describe WebauthnCredential do
  it "advances sign_count and records last_used_at" do
    credential = create(:webauthn_credential, sign_count: 5)

    credential.advance_sign_count!(6)

    expect(credential.reload.sign_count).to eq(6)
    expect(credential.last_used_at).to be_present
  end

  it "raises ClonedAuthenticator when the count does not advance" do
    credential = create(:webauthn_credential, sign_count: 5)

    expect { credential.advance_sign_count!(5) }.to raise_error(Passkeys::ClonedAuthenticator)

    expect(credential.reload.sign_count).to eq(5)
  end

  # Platform passkeys (Apple/Google) always report sign_count 0 — per WebAuthn
  # §7.2 that means "counter unsupported", NOT a clone. Must accept it on every
  # sign-in, or counter-less authenticators can never sign in twice.
  it "accepts a zero sign_count without flagging a clone (counter-less passkey)" do
    zero = create(:webauthn_credential, sign_count: 0)

    expect { zero.advance_sign_count!(0) }.not_to raise_error

    expect(zero.reload.last_used_at).to be_present
    expect(zero.sign_count).to eq(0)
  end

  it "does not lower a stored counter when the authenticator reports zero" do
    credential = create(:webauthn_credential, sign_count: 5)

    credential.advance_sign_count!(0)

    expect(credential.reload.sign_count).to eq(5)
    expect(credential.last_used_at).to be_present
  end

  it "is discardable (kept scope excludes discarded)" do
    credential = create(:webauthn_credential)

    credential.discard!

    expect(WebauthnCredential.kept).not_to include(credential)
  end

  describe "audit trail" do
    it "writes user.passkey_added on create, in-transaction" do
      expect { create(:webauthn_credential) }
        .to change { ActivityLog.where(action: "user.passkey_added", visibility: "personal").count }.by(1)
    end

    # #826: dirty tracking is in-memory, so a second request's stale copy needs the
    # database to say who discarded. Two loaded instances reproduce that.
    it "writes one removal row when two separately-loaded instances both discard" do
      credential = create(:webauthn_credential)
      first = WebauthnCredential.find(credential.id)
      second = WebauthnCredential.find(credential.id)

      expect {
        first.discard!
        second.discard!
      }.to change { ActivityLog.where(action: "user.passkey_removed").count }.by(1)
    end

    it "reports whether it won the discard, so a loser can be told apart" do
      credential = create(:webauthn_credential)
      first = WebauthnCredential.find(credential.id)
      second = WebauthnCredential.find(credential.id)

      first_result = first.discard!
      second_result = second.discard!

      expect(first_result).to be(true)
      expect(second_result).to be(false)
    end

    it "writes user.passkey_removed on discard" do
      credential = create(:webauthn_credential)

      expect { credential.discard! }
        .to change { ActivityLog.where(action: "user.passkey_removed", trackable: credential.user).count }.by(1)
    end

    it "does not write a row when undiscarding a passkey" do
      credential = create(:webauthn_credential)
      credential.discard!

      expect { credential.undiscard! }.not_to change { ActivityLog.count }
    end

    # A repeat discard! must not look like a fresh removal: this row is the only record of it.
    it "does not write a second row when an already-discarded passkey is discarded again" do
      credential = create(:webauthn_credential)
      credential.discard!

      expect { credential.discard! }
        .not_to change { ActivityLog.where(action: "user.passkey_removed").count }
    end

    it "writes again when a restored passkey is removed a second time" do
      credential = create(:webauthn_credential)
      credential.discard!
      credential.undiscard!

      expect { credential.discard! }
        .to change { ActivityLog.where(action: "user.passkey_removed", trackable: credential.user).count }.by(1)
    end

    it "does not write a row when advancing sign_count" do
      credential = create(:webauthn_credential, sign_count: 5)

      expect { credential.advance_sign_count!(6) }.not_to change { ActivityLog.count }
    end

    # #826: the discard claim and its audit row share a transaction, so the claim rolls back too.
    it "rolls back the discard when the removal audit write fails" do
      credential = create(:webauthn_credential)
      allow(ActivityLog).to receive(:record_security_event!)
        .with(hash_including(action: "user.passkey_removed"))
        .and_raise(ActiveRecord::StatementInvalid, "boom")

      expect { credential.discard! }.to raise_error(ActiveRecord::StatementInvalid)

      expect(credential.reload.discarded_at).to be_nil
      expect(WebauthnCredential.kept).to include(credential)
    end

    it "rolls back the credential when the audit write fails" do
      # Creating the user writes audit rows, so it is built before the stub.
      user = create(:user)
      allow(ActivityLog).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, "boom")

      expect { create(:webauthn_credential, user: user) }.to raise_error(ActiveRecord::StatementInvalid)

      expect(WebauthnCredential.count).to eq(0)
    end
  end
end
