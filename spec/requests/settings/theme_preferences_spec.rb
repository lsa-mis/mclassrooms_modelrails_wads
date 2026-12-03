require "rails_helper"

RSpec.describe "Account Theme Preferences", type: :request do
  describe "unauthenticated access" do
    it "redirects PATCH /account/theme_preference to sign in" do
      patch settings_theme_preference_path
      expect(response).to redirect_to(new_session_path)
    end
  end

  context "authenticated" do
    def signed_in_user_with_system_theme
      create(:user).tap do |user|
        sign_in(user)
        user.create_preferences!(theme: "system")
      end
    end

    describe "PATCH /account/theme_preference" do
      it "updates the theme" do
        user = signed_in_user_with_system_theme

        patch settings_theme_preference_path, params: { user_preferences: { theme: "dark" } }

        expect(user.preferences.reload.theme).to eq("dark")
        expect(flash[:notice]).to eq(I18n.t("settings.theme_preferences.update.success"))
      end

      it "updates the theme from the toggle's top-level field" do
        user = signed_in_user_with_system_theme

        patch settings_theme_preference_path, params: { theme: "dark" }

        expect(user.preferences.reload.theme).to eq("dark")
      end

      # Same redirect either way; only the message differs (#526).
      it "rejects an unknown theme with an alert, to the same destination" do
        user = signed_in_user_with_system_theme

        patch settings_theme_preference_path, params: { user_preferences: { theme: "chartreuse" } }

        expect(response).to redirect_to(edit_settings_profile_path)
        expect(flash[:alert]).to eq(I18n.t("settings.theme_preferences.update.invalid_theme"))
        expect(user.preferences.reload.theme).not_to eq("chartreuse")
      end

      it "responds with turbo stream" do
        signed_in_user_with_system_theme

        patch settings_theme_preference_path,
          params: { user_preferences: { theme: "dark" } },
          headers: { "Accept" => "text/vnd.turbo-stream.html" }

        expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      end
    end

    describe "PATCH with invalid theme" do
      it "redirects with alert for invalid theme" do
        signed_in_user_with_system_theme

        patch settings_theme_preference_path, params: { user_preferences: { theme: "neon" } }

        expect(response).to redirect_to(edit_settings_profile_path)
      end
    end

    # Stubbing the policy to deny proves authorize is actually being
    # invoked. Without it, the action would proceed and never set the
    # not_authorized flash.
    describe "Pundit authorization wiring" do
      it "raises NotAuthorizedError → redirects when the policy denies update" do
        user = signed_in_user_with_system_theme
        allow(Settings::ThemePreferencesPolicy).to receive(:new)
          .and_return(instance_double(Settings::ThemePreferencesPolicy, update?: false))

        patch settings_theme_preference_path, params: { user_preferences: { theme: "dark" } }

        expect(response).to have_http_status(:redirect)
        expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
        expect(user.preferences.reload.theme).to eq("system")
      end
    end
  end
end
