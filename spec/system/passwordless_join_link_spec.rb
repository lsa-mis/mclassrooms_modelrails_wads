require "rails_helper"

RSpec.describe "Passwordless join-link signup", type: :system do
  # Config, not stubs, so the server thread the browser hits sees it. `around` restores it
  # even when a global setup hook (a Ferrum timeout) raises before this group's `before`.
  around do |example|
    original_strategies = Rails.configuration.x.signup.permitted_join_strategies
    original_mode = Rails.configuration.x.signup.mode
    Rails.configuration.x.signup.permitted_join_strategies = [ :invite, :open_link ]
    Rails.configuration.x.signup.mode = :open
    example.run
  ensure
    Rails.configuration.x.signup.permitted_join_strategies = original_strategies
    Rails.configuration.x.signup.mode = original_mode
  end

  # default_self_join_role looks up the global "member" role.
  def ensure_global_member_role
    Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
  end

  # Shared helper: visit the join confirmation page and POST the join form so that
  # session[:pending_join_token] is set on the server-side session (cookie store).
  # button_to triggers a Turbo form submission (TURBO_STREAM); using execute_script
  # for a native browser form POST ensures the browser follows the 302 redirect
  # and stores the session cookie for all subsequent requests in this Playwright
  # session — the same pattern used by invite_only_signup_spec.
  def confirm_join_link(join_workspace, join_link)
    visit workspace_join_path(join_workspace, token: join_link.plaintext_token)

    # Native form POST via execute_script bypasses Turbo's fetch-based submission.
    # forgery_protection is disabled in test env, so no CSRF token needed.
    page.execute_script(<<~JS)
      const form = document.createElement("form");
      form.method = "POST";
      form.action  = window.location.href;
      document.body.appendChild(form);
      form.submit();
    JS

    expect(page).to have_current_path(new_session_path, wait: 5)
  end

  # Shared helper: navigate to the session entry page, enter email to request a
  # magic link, then complete signup via the token from the delivered mail.
  def complete_magic_link_signup(email:, first_name:, last_name:)
    visit new_session_path
    token = request_magic_link(email)

    visit magic_link_callback_path(token: token)

    fill_in I18n.t("magic_link_callbacks.new_registration.first_name_label"), with: first_name
    fill_in I18n.t("magic_link_callbacks.new_registration.last_name_label"), with: last_name
    click_button I18n.t("magic_link_callbacks.new_registration.submit")
    # Wait for the redirect to complete so DB writes are committed before find_by.
    expect(page).to have_text(I18n.t("magic_link_callbacks.create.registered"))
  end

  describe "happy path: brand-new user lands on open join link then signs up via magic link" do
    it "admits the user as a member of the workspace" do
      ensure_global_member_role
      join_workspace = create(:workspace, join_policy: :open_link)
      join_link = create(:workspace_join_link, workspace: join_workspace)

      # 1. Visit the join confirmation page and confirm — stashes token in session.
      confirm_join_link(join_workspace, join_link)

      # 2. Navigate to the sign-in / session entry to request a magic link.
      #    session[:pending_join_token] persists across this navigation.
      complete_magic_link_signup(
        email: "joiner@example.com",
        first_name: "Jo",
        last_name: "Iner"
      )

      # 3. Assert DB state: user created AND membership kept.
      user = User.find_by(email_address: "joiner@example.com")
      expect(user).to be_present
      expect(user.memberships.kept.where(workspace: join_workspace)).to exist
    end
  end

  describe "stale/closed-link no-op: link is revoked before signup completes" do
    it "signs the user up successfully but does NOT grant workspace membership" do
      ensure_global_member_role
      join_workspace = create(:workspace, join_policy: :open_link)
      join_link = create(:workspace_join_link, workspace: join_workspace)

      # 1. Confirm the join link — stashes token.
      confirm_join_link(join_workspace, join_link)

      # 2. Revoke the link BEFORE the user finishes signup.
      join_link.update!(revoked_at: Time.current)

      # 3. Proceed through magic-link signup. No error should be raised.
      complete_magic_link_signup(
        email: "latecomer@example.com",
        first_name: "Late",
        last_name: "Comer"
      )

      # 4. Account is created.
      user = User.find_by(email_address: "latecomer@example.com")
      expect(user).to be_present

      # 5. No membership — silent no-op branch in accept_pending_join_link!.
      expect(user.memberships.kept.where(workspace: join_workspace)).not_to exist
    end
  end

  describe "stale/closed-link no-op: workspace join policy reverted before signup completes" do
    it "signs the user up successfully but does NOT grant workspace membership" do
      ensure_global_member_role
      join_workspace = create(:workspace, join_policy: :open_link)
      join_link = create(:workspace_join_link, workspace: join_workspace)

      # 1. Confirm the join link — stashes token.
      confirm_join_link(join_workspace, join_link)

      # 2. Revert workspace to invite-only BEFORE signup finishes (open_join? → false).
      join_workspace.update_column(:join_policy, :invite_only)

      # 3. Proceed through magic-link signup. No error should be raised.
      complete_magic_link_signup(
        email: "tooslow@example.com",
        first_name: "Too",
        last_name: "Slow"
      )

      # 4. Account is created — signup succeeded despite policy change.
      user = User.find_by(email_address: "tooslow@example.com")
      expect(user).to be_present

      # 5. No membership — open_join? returned false, silent no-op branch taken.
      expect(user.memberships.kept.where(workspace: join_workspace)).not_to exist
    end
  end
end
