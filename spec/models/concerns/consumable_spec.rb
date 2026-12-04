require "rails_helper"

# Exercises the shared atomic-consume contract directly, through MagicLinkToken
# as a representative host. The per-model specs (magic_link_token,
# reauthentication_challenge, webauthn_challenge) cover their own wrappers.
RSpec.describe Consumable do
  def minted_token_digest
    MagicLinkToken.digest(MagicLinkToken.create_for_email("consumable@example.com"))
  end

  it "consumes exactly one matching, unexpired, unconsumed row" do
    digest = minted_token_digest

    consumed = MagicLinkToken.consume_matching(token_digest: digest)

    expect(consumed).to eq(1)
  end

  it "is single-use — a second consume of the same row consumes nothing" do
    digest = minted_token_digest

    expect(MagicLinkToken.consume_matching(token_digest: digest)).to eq(1)
    expect(MagicLinkToken.consume_matching(token_digest: digest)).to eq(0)
  end

  it "consumes nothing once the row has expired" do
    digest = minted_token_digest

    travel 16.minutes do
      expect(MagicLinkToken.consume_matching(token_digest: digest)).to eq(0)
    end
  end
end
