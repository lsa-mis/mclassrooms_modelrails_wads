require "rails_helper"

# Regression coverage for the shared header rendering inside a Rails engine
# (markdowndocs). The header renders `avatar_for`, which calls
# `image_tag variant` — and `image_tag` resolves the variant into a URL
# through the *current* rendering context's URL helpers. From inside the
# markdowndocs engine, the engine's routes don't include Active Storage
# routes, so the resolution fails with:
#
#   Can't resolve image into URL:
#   undefined method 'to_model' for an instance of ActiveStorage::VariantWithRecord
#
# The fix is to anchor the resolution through `main_app.url_for(variant)`
# in both `avatar_helper#render_upload_avatar` and
# `workspace_helper#render_workspace_logo`.
RSpec.describe "Header rendering inside engines (avatar URL resolution)", type: :request do
  def sign_in_user_with_avatar
    user = create(:user)
    user.avatar.attach(fixture_file_upload("avatar.png", "image/png"))
    user.update!(avatar_source: "upload")
    sign_in(user)
  end

  def sign_in_member_of_workspace_with_logo
    user = create(:user)
    workspace = create(:workspace)
    role = Role.find_or_create_by!(slug: "owner", workspace_id: nil) do |r|
      r.name = "Owner"
      r.permissions = { manage_workspace: true, manage_members: true, manage_projects: true, manage_settings: true }
    end
    create(:membership, user: user, workspace: workspace, role: role)
    workspace.logo.attach(fixture_file_upload("avatar.png", "image/png"))
    sign_in(user)
  end

  context "authenticated user with an uploaded avatar visiting a markdowndocs engine page" do
    it "renders /docs without raising 'Can't resolve image into URL'" do
      sign_in_user_with_avatar

      # Without main_app.url_for(variant), avatar_for raises ActionView::Template::Error.
      # Assert on parsed markup, not a regex, so source scanners do not misread it.
      get "/docs/developer/local-development"

      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      avatar_img = doc.at_css("#user_avatar_header img")
      expect(avatar_img).not_to be_nil, "avatar img tag should render inside #user_avatar_header"
      expect(avatar_img["src"]).to match(%r{/rails/active_storage/(blobs|representations)/})
    end
  end

  context "authenticated user whose workspace has a logo, visiting a markdowndocs engine page" do
    it "does not raise when the workspace switcher or any workspace_icon_for call is reached from an engine context" do
      sign_in_member_of_workspace_with_logo

      # workspace_icon_for resolves the logo variant with the same main_app.url_for fix.
      get "/docs/developer/local-development"

      expect(response).to have_http_status(:ok)
    end
  end
end
