require "rails_helper"

# FU-1: a logged-out visitor can be lured into POSTing an open-link join
# confirmation, which parks the token in the session. That token must never
# silently force-join whoever authenticates next — a pre-existing user who then
# signs in normally is offered an explicit Join / Dismiss banner instead.
RSpec.describe "Pending join banner (drive-by re-consent)", type: :system do
  # Config, not stubs, so the server thread the browser hits sees it. `around` restores it
  # even when a global setup hook (a Ferrum timeout) raises before this group's `before`.
  around do |example|
    original_strategies = Rails.configuration.x.signup.permitted_join_strategies
    Rails.configuration.x.signup.permitted_join_strategies = [ :invite, :open_link ]
    example.run
  ensure
    Rails.configuration.x.signup.permitted_join_strategies = original_strategies
  end

  def park_pending_join_then_sign_in
    Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
    join_workspace = create(:workspace, name: "Lured Co", join_policy: "open_link")
    link = create(:workspace_join_link, workspace: join_workspace)
    existing_user = create(:user, first_name: "Ada", last_name: "Lovelace")

    # Lure: park a pending join as a logged-out visitor, then sign in normally.
    visit workspace_join_path(join_workspace, token: link.plaintext_token)
    click_button I18n.t("workspaces.joins.show.join_button", workspace_name: join_workspace.name)
    expect(page).to have_text(I18n.t("sessions.new.title"))
    sign_in_via_form(existing_user)
    [ existing_user, join_workspace ]
  end

  it "does not auto-join, and offers an explicit Join / Dismiss banner" do
    existing_user, join_workspace = park_pending_join_then_sign_in

    expect(page).to have_css("#pending-join-banner")
    expect(page).to have_text(I18n.t("workspaces.pending_join_banner.message", workspace_name: join_workspace.name))
    expect(existing_user.memberships.kept.where(workspace: join_workspace)).not_to exist
  end

  # #770: a live region announces information, not interactive content —
  # role=status wrapping the buttons flattened their labels into narration.
  # The status scope is the MESSAGE only; the banner itself is a labelled
  # region (UI::Banner, #731) and both buttons live outside the status subtree.
  it "scopes role=status to the message, with both buttons outside the live region" do
    _existing_user, join_workspace = park_pending_join_then_sign_in

    banner = find("#pending-join-banner")
    expect(banner["role"]).to eq("region")
    expect(banner).to have_css("[role='status']", text: I18n.t("workspaces.pending_join_banner.message", workspace_name: join_workspace.name))
    expect(banner).to have_no_css("[role='status'] button")
    expect(banner).to have_no_css("[role='status'] form")
  end

  it "Join admits the user and clears the banner" do
    existing_user, join_workspace = park_pending_join_then_sign_in

    within "#pending-join-banner" do
      click_button I18n.t("workspaces.pending_join_banner.join", workspace_name: join_workspace.name)
    end
    expect(page).not_to have_css("#pending-join-banner")
    expect(existing_user.memberships.kept.where(workspace: join_workspace)).to exist
  end

  it "Dismiss clears the banner without joining" do
    existing_user, join_workspace = park_pending_join_then_sign_in

    within "#pending-join-banner" do
      click_button I18n.t("workspaces.pending_join_banner.dismiss")
    end
    expect(page).not_to have_css("#pending-join-banner")
    expect(existing_user.memberships.kept.where(workspace: join_workspace)).not_to exist
  end

  it "renders join as an info-paired secondary button and dismiss as a text button" do
    _existing_user, join_workspace = park_pending_join_then_sign_in

    within "#pending-join-banner" do
      # Class pinned to label — "some secondary and some text button exist"
      # stayed green with the two swapped. Join carries the info signal
      # pairing (text-info/border-info-border) over btn-secondary's default
      # text-text-body, unproven on bg-info-surface (panel CP3).
      expect(page).to have_css("button.btn-secondary.text-info.border-info-border[type='submit']",
        text: I18n.t("workspaces.pending_join_banner.join", workspace_name: join_workspace.name))
      expect(page).to have_css("button.btn-text[type='submit']",
        text: I18n.t("workspaces.pending_join_banner.dismiss"))
    end
  end

  it "banner is axe-clean at AAA (both themes)" do
    _existing_user, _join_workspace = park_pending_join_then_sign_in
    axe_options = { runOnly: { type: "tag", values: [ "wcag2aaa" ] } }

    expect(page).to have_css("#pending-join-banner")
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "AAA violations on pending-join banner: #{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
