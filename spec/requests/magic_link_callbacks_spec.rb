require "rails_helper"

RSpec.describe "Magic Link Callbacks", type: :request do
  def token_for_existing_user
    MagicLinkToken.create_for_email(create(:user).email_address)
  end

  def magic_link_params
    { user: { first_name: "Magic", last_name: "Link" } }
  end

  def signup_token_for(email)
    plaintext = SecureRandom.urlsafe_base64(32)
    record = create(:magic_link_token, email: email, token_digest: MagicLinkToken.digest(plaintext))
    [ plaintext, record ]
  end

  def park_pending_invitation(workspace, email:)
    stub_signup_mode(:invite_only)
    invitation = create(:invitation, invitable: workspace, email: email)
    post accept_invitation_path(token: invitation.token)
    invitation
  end

  def park_open_link_workspace
    allow(Rails.configuration.x.signup).to receive(:permitted_join_strategies)
      .and_return([ :invite, :open_link ])
    stub_signup_mode(:open)
    Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
    join_workspace = create(:workspace, join_policy: :open_link)
    join_link = create(:workspace_join_link, workspace: join_workspace)
    post workspace_join_path(workspace_slug: join_workspace.slug, token: join_link.plaintext_token)
    join_workspace
  end

  describe "GET /magic_link_callback/:token" do
    context "valid token for existing user (SEC-5: GET only confirms)" do
      it "renders a confirmation page without consuming the token" do
        token = token_for_existing_user

        get magic_link_callback_path(token: token)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("magic_link_callbacks.confirm.title"))
        expect(MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token)).consumed_at).to be_nil
      end

      it "does not establish a session on the GET" do
        token = token_for_existing_user

        get magic_link_callback_path(token: token)
        expect(response.cookies["session_id"]).to be_nil

        get edit_settings_profile_path
        expect(response).to redirect_to(new_session_path)
      end

      it "renders the cancel link as a text button" do
        token = token_for_existing_user

        get magic_link_callback_path(token: token)

        expect(Capybara.string(response.body)).to have_css("a.btn-text",
          text: I18n.t("magic_link_callbacks.confirm.cancel"))
      end
    end

    context "valid token for new email (no existing user)" do
      it "renders the registration form" do
        token = MagicLinkToken.create_for_email("brand-new@example.com")

        get magic_link_callback_path(token: token)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("magic_link_callbacks.new_registration.title"))
      end

      it "does not consume the token" do
        token = MagicLinkToken.create_for_email("brand-new@example.com")

        get magic_link_callback_path(token: token)

        token_record = MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token))
        expect(token_record.consumed_at).to be_nil
      end
    end

    context "invalid token" do
      it "redirects to sign in with an alert" do
        get magic_link_callback_path(token: "totally-bogus-token")

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to be_present
      end
    end

    context "already-consumed token" do
      it "redirects to sign in" do
        user = create(:user)
        token = MagicLinkToken.create_for_email(user.email_address)
        MagicLinkToken.consume!(token)

        get magic_link_callback_path(token: token)

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to be_present
      end

      # A spent link re-presented by its signed-in owner is not a failure (#846).
      # The GET still consumes nothing and starts no session; it only stops lying.
      it "tells the signed-in owner they are already signed in, and starts no session" do
        user = create(:user)
        token = MagicLinkToken.create_for_email(user.email_address)
        MagicLinkToken.consume!(token)
        sign_in(user)

        expect { get magic_link_callback_path(token: token) }
          .not_to change { user.sessions.count }

        expect(response).not_to redirect_to(new_session_path)
        expect(flash[:alert]).to be_blank
        expect(flash[:notice]).to eq(I18n.t("authentication.already_signed_in"))
      end

      # The fence, mirrored from the sign-in POST: only the address the token
      # belongs to may read a spent token as its own replay.
      it "still rejects a spent token belonging to a different address" do
        user = create(:user)
        other = create(:user)
        others_token = MagicLinkToken.create_for_email(other.email_address)
        MagicLinkToken.consume!(others_token)
        sign_in(user)

        get magic_link_callback_path(token: others_token)

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("magic_link_callbacks.show.invalid"))
      end

      # Superseded is not redeemed: an older link the owner never clicked is invalid,
      # not a replay (#1083).
      it "rejects a superseded link the signed-in owner never clicked" do
        user = create(:user)
        superseded = MagicLinkToken.create_for_email(user.email_address)
        MagicLinkToken.create_for_email(user.email_address)
        sign_in(user)

        expect { get magic_link_callback_path(token: superseded) }
          .not_to change { user.sessions.count }

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("magic_link_callbacks.show.invalid"))
      end
    end

    context "expired token" do
      it "redirects to sign in" do
        user = create(:user)
        token = MagicLinkToken.create_for_email(user.email_address)
        MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token)).update!(expires_at: 1.hour.ago)

        get magic_link_callback_path(token: token)

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to be_present
      end
    end
  end

  # The sign-in POST (SEC-5's state-changing half) moved to
  # spec/requests/magic_link_callbacks/sessions_spec.rb with the resource (#1007).

  describe "POST /magic_link_callback/:token" do
    context "valid token and valid user params" do
      it "creates the user" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("newreg@example.com")

        expect {
          post magic_link_callback_path(token: token), params: {
            user: { first_name: "Jane", last_name: "Doe" }
          }
        }.to change(User, :count).by(1)
      end

      it "creates a verified email authentication" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("newreg@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Jane", last_name: "Doe" }
        }

        user = User.find_by(email_address: "newreg@example.com")
        auth = user.authentications.find_by(provider: "email")
        expect(auth).to be_present
        expect(auth.verified_at).to be_present
      end

      # #903: the signup path no longer copies the address into uid.
      it "identifies the email authentication by the user's id, not their address" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("newreg@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Jane", last_name: "Doe" }
        }

        user = User.find_by(email_address: "newreg@example.com")
        expect(user.authentications.sole.uid).to eq(user.id.to_s)
      end

      it "consumes the token" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("newreg@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Jane", last_name: "Doe" }
        }

        token_record = MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token))
        expect(token_record.consumed_at).to be_present
      end

      it "signs in and redirects to root" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("newreg@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Jane", last_name: "Doe" }
        }

        expect(response).to redirect_to(root_path)
      end

      it "leaves exactly one welcome notification on the new account" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("newreg@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Jane", last_name: "Doe" }
        }

        registrant = User.find_by(email_address: "newreg@example.com")
        expect(Noticed::Notification.where(recipient: registrant,
                                           type: "WelcomeNotifier::Notification").count).to eq 1
      end
    end

    context "valid token but invalid user params" do
      it "returns unprocessable entity for blank first_name" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("baddatauser@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "", last_name: "Doe" }
        }

        expect(response).to have_http_status(:unprocessable_entity)
      end

      it "re-renders the registration form" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("baddatauser@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "", last_name: "Doe" }
        }

        expect(response.body).to include(I18n.t("magic_link_callbacks.new_registration.title"))
      end

      it "does not consume the token" do
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("baddatauser@example.com")

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "", last_name: "Doe" }
        }

        token_record = MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token))
        expect(token_record.consumed_at).to be_nil
      end
    end

    context "invalid token" do
      it "redirects to sign in" do
        post magic_link_callback_path(token: "garbage"), params: {
          user: { first_name: "Jane", last_name: "Doe" }
        }

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to be_present
      end
    end

    context "already-consumed token" do
      it "redirects to sign in" do
        token = MagicLinkToken.create_for_email("consumed-reg@example.com")
        MagicLinkToken.consume!(token)

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Test", last_name: "User" }
        }

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to be_present
      end

      # A double-submitted registration form: the second POST must answer what the
      # first did (the welcome), not an expiry alert, and create no second user.
      it "answers a replayed registration with the welcome, not an expiry alert" do
        # The first POST must get past the signups gate to consume the token.
        stub_signup_mode(:open)
        token = MagicLinkToken.create_for_email("double@example.com")
        params = { user: { first_name: "Nell", last_name: "Ramirez" } }
        post magic_link_callback_path(token: token), params: params

        expect { post magic_link_callback_path(token: token), params: params }
          .not_to change(User, :count)

        expect(response).not_to redirect_to(new_session_path)
        expect(flash[:alert]).to be_blank
        expect(flash[:notice]).to eq(I18n.t("magic_link_callbacks.create.registered"))
      end

      it "still rejects a spent registration token presented by a different signed-in user" do
        token = MagicLinkToken.create_for_email("someone-else@example.com")
        MagicLinkToken.consume!(token)
        sign_in(create(:user))

        post magic_link_callback_path(token: token), params: {
          user: { first_name: "Nell", last_name: "Ramirez" }
        }

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("magic_link_callbacks.create.invalid"))
      end
    end
  end

  describe "POST /magic_link_callback/:token (new-user signup)" do
    context "in invite_only mode without an invitation token in session" do
      it "redirects to new_session_path with 303 and creates no User" do
        stub_signup_mode(:invite_only)
        plaintext_token, = signup_token_for("newml@example.com")

        expect {
          post magic_link_callback_path(token: plaintext_token), params: magic_link_params
        }.not_to change(User, :count)

        expect(response).to redirect_to(new_session_path)
        expect(response).to have_http_status(:see_other)
        expect(flash[:alert]).to include(I18n.t("registrations.closed.oauth_blocked"))
      end

      it "does NOT consume the magic-link token" do
        stub_signup_mode(:invite_only)
        plaintext_token, token_record = signup_token_for("newml@example.com")

        post magic_link_callback_path(token: plaintext_token), params: magic_link_params

        expect(token_record.reload.consumed_at).to be_nil
      end
    end

    context "in invite_only mode with a valid invitation token in session" do
      it "creates the user, consumes the token, accepts the invitation" do
        workspace = create(:workspace)
        invitation = park_pending_invitation(workspace, email: "newml@example.com")
        plaintext_token, token_record = signup_token_for("newml@example.com")

        expect {
          post magic_link_callback_path(token: plaintext_token), params: magic_link_params
        }.to change(User, :count).by(1)

        expect(token_record.reload.consumed_at).to be_present
        expect(invitation.reload).to be_accepted

        new_user = User.find_by(email_address: "newml@example.com")
        expect(new_user.workspaces).to include(workspace)
      end
    end

    context "in invite_only mode for an address with an access request" do
      it "registers an admitted address, onboards a workspace, and deletes the request" do
        stub_signup_mode(:invite_only)
        stub_access_requests
        create(:access_request, email_address: "newml@example.com", admitted_at: Time.current)
        plaintext_token, token_record = signup_token_for("newml@example.com")

        expect {
          post magic_link_callback_path(token: plaintext_token), params: magic_link_params
        }.to change(User, :count).by(1).and change(AccessRequest, :count).by(-1)

        new_user = User.find_by(email_address: "newml@example.com")
        expect(new_user.workspaces.count).to eq(1)
        expect(token_record.reload.consumed_at).to be_present
      end

      it "refuses a pending address as it refuses any closed sign-up" do
        stub_signup_mode(:invite_only)
        stub_access_requests
        create(:access_request, email_address: "newml@example.com")
        plaintext_token, = signup_token_for("newml@example.com")

        expect {
          post magic_link_callback_path(token: plaintext_token), params: magic_link_params
        }.not_to change(User, :count)

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to include(I18n.t("registrations.closed.oauth_blocked"))
        expect(AccessRequest.exists?(email_address: "newml@example.com")).to be true
      end

      it "refuses an admitted address once access requests are switched off" do
        stub_signup_mode(:invite_only)
        stub_access_requests(enabled: false)
        create(:access_request, email_address: "newml@example.com", admitted_at: Time.current)
        plaintext_token, = signup_token_for("newml@example.com")

        expect {
          post magic_link_callback_path(token: plaintext_token), params: magic_link_params
        }.not_to change(User, :count)

        expect(response).to redirect_to(new_session_path)
        expect(flash[:alert]).to include(I18n.t("registrations.closed.oauth_blocked"))
        expect(AccessRequest.exists?(email_address: "newml@example.com")).to be true
      end
    end

    context "when the magic-link token gets consumed concurrently (race)" do
      it "rolls back user creation when token consume returns nil" do
        workspace = create(:workspace)
        invitation = park_pending_invitation(workspace, email: "newml@example.com")
        plaintext_token, = signup_token_for("newml@example.com")
        # Simulate concurrent consumption (returns nil to indicate race-lost)
        allow(MagicLinkToken).to receive(:consume!).and_return(nil)

        expect {
          post magic_link_callback_path(token: plaintext_token), params: magic_link_params
        }.not_to change(User, :count)

        expect(invitation.reload).to be_pending
      end
    end

    context "registration via magic link with a pending open-link join token" do
      it "admits the brand-new magic-link user as a member" do
        join_workspace = park_open_link_workspace
        token = MagicLinkToken.create_for_email("joiner@example.com")

        expect {
          post magic_link_callback_path(token: token), params: {
            user: { first_name: "Jo", last_name: "Iner" }
          }
        }.to change(User, :count).by(1)

        user = User.find_by(email_address: "joiner@example.com")
        expect(user.memberships.kept.where(workspace: join_workspace)).to exist
      end

      # Privacy (T14d): a suspended workspace behaves like a revoked link here.
      # Signup still succeeds, with no membership and no hint that the workspace is locked.
      context "when the workspace was suspended between parking and signup" do
        it "signs up the user without granting membership or leaking the lock" do
          join_workspace = park_open_link_workspace
          join_workspace.suspend!
          token = MagicLinkToken.create_for_email("suspended-joiner@example.com")

          expect {
            post magic_link_callback_path(token: token), params: {
              user: { first_name: "Sus", last_name: "Pended" }
            }
          }.to change(User, :count).by(1)

          user = User.find_by(email_address: "suspended-joiner@example.com")
          expect(user.memberships.kept.where(workspace: join_workspace)).not_to exist
          expect(flash[:alert]).not_to eq(I18n.t("workspaces.locked_notice"))
        end
      end

      # A silent no-op, unlike an invitation: an open-link visitor was never a member.
      %i[archive discard].each do |lifecycle_action|
        lifecycle_name = lifecycle_action == :archive ? "archived" : "deleted"

        context "when the workspace is #{lifecycle_name} between parking and signup" do
          it "signs up the user without granting membership or leaking the lock" do
            join_workspace = park_open_link_workspace
            join_workspace.public_send("#{lifecycle_action}!")
            token = MagicLinkToken.create_for_email("#{lifecycle_name}-joiner@example.com")

            expect {
              post magic_link_callback_path(token: token), params: {
                user: { first_name: "Test", last_name: "Joiner" }
              }
            }.to change(User, :count).by(1)

            user = User.find_by(email_address: "#{lifecycle_name}-joiner@example.com")
            expect(user.memberships.kept.where(workspace: join_workspace)).not_to exist
            expect(flash[:alert]).not_to eq(I18n.t("workspaces.locked_notice"))
            expect(flash[:alert]).not_to match(/archived|deleted|locked|suspended/i)
          end
        end
      end

      # Backstop for the TOCTOU window: admit raising NotAdmittableError mid-signup
      # must roll back with no orphaned User. Stubbed; only this race reaches the rescue.
      context "when the workspace goes non-admittable under admit's lock (race)" do
        it "rolls back the whole signup with no orphaned user and generic copy" do
          park_open_link_workspace
          allow_any_instance_of(Workspace)
            .to receive(:admit).and_raise(Workspace::NotAdmittableError)
          token = MagicLinkToken.create_for_email("raced-joiner@example.com")

          expect {
            post magic_link_callback_path(token: token), params: {
              user: { first_name: "Ra", last_name: "Ced" }
            }
          }.not_to change(User, :count)

          expect(flash[:alert]).to eq(I18n.t("magic_link_callbacks.create.invalid"))
          expect(flash[:alert]).not_to match(/archived|deleted|locked|suspended/i)
        end
      end
    end

    context "registration via magic link with a pending invitation" do
      it "accepts the invitation and creates the membership" do
        park_pending_invitation(create(:workspace), email: "invitee@example.com")
        token = MagicLinkToken.create_for_email("invitee@example.com")

        expect {
          post magic_link_callback_path(token: token), params: {
            user: { first_name: "In", last_name: "Vitee" }
          }
        }.to change(User, :count).by(1)

        user = User.find_by(email_address: "invitee@example.com")
        expect(user.memberships.kept).to exist
      end

      # The parked token is cleared, or a retry hits the same rejection forever.
      context "when the invitation's workspace is archived after being parked" do
        it "fails cleanly on the first attempt, clears the token, then succeeds on retry" do
          inv_workspace = create(:workspace)
          invitation = park_pending_invitation(inv_workspace, email: "invitee@example.com")
          inv_workspace.archive!
          # Open mode isolates the parked-token trap from the invite_only gate,
          # which would block the retry for an unrelated reason.
          stub_signup_mode(:open)
          first_token = MagicLinkToken.create_for_email("invitee@example.com")

          expect {
            post magic_link_callback_path(token: first_token), params: {
              user: { first_name: "In", last_name: "Vitee" }
            }
          }.not_to change(User, :count)

          expect(session[:pending_invitation_token]).to be_nil
          expect(flash[:alert]).not_to match(/archived|deleted|locked|suspended/i)
          expect(invitation.reload).to be_pending

          retry_token = MagicLinkToken.create_for_email("invitee@example.com")

          expect {
            post magic_link_callback_path(token: retry_token), params: {
              user: { first_name: "In", last_name: "Vitee" }
            }
          }.to change(User, :count).by(1)

          user = User.find_by(email_address: "invitee@example.com")
          expect(user).to be_present
          expect(user.memberships.kept.where(workspace: inv_workspace)).not_to exist
        end
      end
    end
  end
end
