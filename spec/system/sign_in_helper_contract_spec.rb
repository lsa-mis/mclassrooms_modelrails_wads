require "rails_helper"

# `sign_in_via_form` is the setup funnel for 58 system spec files, so a defect
# in it fails an arbitrary spec that has nothing to do with authentication —
# which is how #846 surfaced, in a docs-mode-persistence spec.
#
# The defect was two writers to one slot. `MagicLinkToken.create_for_email`
# supersedes every prior unconsumed token for an address (a partial unique
# index enforces one), and the helper drove the app into minting one and then
# minted a second itself. Whenever the app's mint landed after the test's, the
# token the test was about to click was already dead — and because the session
# had begun, the callback's rejection redirected to root_path, producing the
# signed-in homepage carrying "invalid or has expired" that CI reported.
#
# This pins the property that makes that impossible rather than the symptom:
# ONE mint per sign-in. A returning form-POST prelude fails here, loudly, in a
# spec named for the contract — not intermittently, three days later, in
# somebody else's file.
RSpec.describe "sign_in_via_form contract", type: :system do
  it "mints exactly one magic-link token, so nothing can supersede it mid-flow" do
    user = create(:user)

    expect { sign_in_via_form(user) }
      .to change { MagicLinkToken.where(email: user.email_address).count }.by(1)
  end

  # "Redeemed a second time", not "replayed": a spent link CAN be presented
  # again and is answered courteously for its owner (already signed in). What
  # it cannot do is start a session — consume! is single-use.
  it "leaves that token consumed, so it cannot be redeemed a second time" do
    user = create(:user)

    sign_in_via_form(user)

    tokens = MagicLinkToken.where(email: user.email_address)
    expect(tokens.count).to eq(1)
    expect(tokens.first.consumed_at).to be_present
  end

  describe "request_magic_link" do
    it "mints exactly one token, and the app is the party that mints it" do
      user = create(:user)

      visit new_session_path

      expect { request_magic_link(user.email_address) }
        .to change { MagicLinkToken.where(email: user.email_address).count }.by(1)
    end

    it "returns the token the app actually emailed, so the callback accepts it" do
      user = create(:user)

      visit new_session_path
      token = request_magic_link(user.email_address)

      visit magic_link_callback_path(token: token)
      click_button I18n.t("magic_link_callbacks.confirm.sign_in_button")

      expect(page).to have_text(I18n.t("magic_link_callbacks.show.signed_in"))
    end
  end
end
