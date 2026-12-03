# frozen_string_literal: true

require "rails_helper"
require_relative "../../db/migrate/20260903115906_encrypt_invitation_tokens_at_rest"

RSpec.describe EncryptInvitationTokensAtRest do
  it "encrypts plaintext tokens in place, finds them by plaintext, reverses, and is idempotent" do
    migration = described_class.new
    raw_invitations = Class.new(ActiveRecord::Base) { self.table_name = "invitations" }
    raw_authentications = Class.new(ActiveRecord::Base) { self.table_name = "authentications" }
    invitation = create(:invitation)
    plaintext = invitation.token
    raw_invitations.where(id: invitation.id).update_all(token: plaintext)     # force plaintext at rest
    authentication = create(:authentication)
    raw_authentications.where(id: authentication.id).update_all(pending_invitation_token: plaintext)

    # Proves the setup bypassed encryption, or `up` could skip the row and still pass.
    expect(raw_invitations.find(invitation.id).token).to eq(plaintext)
    expect(raw_authentications.find(authentication.id).pending_invitation_token).to eq(plaintext)

    ActiveRecord::Migration.suppress_messages { migration.up }

    expect(raw_invitations.find(invitation.id).token).not_to eq(plaintext)
    expect(Invitation.find_by(token: plaintext)).to eq(invitation)
    expect(Authentication.find(authentication.id).pending_invitation_token).to eq(plaintext)

    encrypted_once = raw_invitations.find(invitation.id).token
    ActiveRecord::Migration.suppress_messages { migration.up }
    expect(raw_invitations.find(invitation.id).token).to eq(encrypted_once)

    ActiveRecord::Migration.suppress_messages { migration.down }
    expect(raw_invitations.find(invitation.id).token).to eq(plaintext)
    expect(raw_authentications.find(authentication.id).pending_invitation_token).to eq(plaintext)
  end

  # Under support_unencrypted_data a plaintext row "decrypts", so `up` would skip
  # every unmigrated row and report success with bearer tokens in the clear.
  it "refuses to run under support_unencrypted_data, before touching any row" do
    migration = described_class.new
    raw_invitations = Class.new(ActiveRecord::Base) { self.table_name = "invitations" }
    invitation = create(:invitation)
    plaintext = invitation.token
    raw_invitations.where(id: invitation.id).update_all(token: plaintext)
    allow(ActiveRecord::Encryption.config).to receive(:support_unencrypted_data).and_return(true)

    expect { ActiveRecord::Migration.suppress_messages { migration.up } }
      .to raise_error(/support_unencrypted_data must be off/)

    expect(raw_invitations.find(invitation.id).token).to eq(plaintext) # untouched
  end
end
