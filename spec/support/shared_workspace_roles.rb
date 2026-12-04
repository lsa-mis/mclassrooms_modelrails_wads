# frozen_string_literal: true

# Request specs stub the :shared tenancy posture, so create(:user) already joined `workspace`;
# these re-role that membership. An editor is a viewer plus an EditorAssignment (RoleResolver#editor?).
module SharedWorkspaceRoles
  def shared_workspace = Workspace.find_by!(slug: TenancyConfig.shared_workspace_slug)

  def stub_shared_workspace(slug)
    workspace = create(:workspace, slug: slug, personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    workspace
  end

  def membership_with(slug)
    user = create(:user)
    membership = Membership.find_by!(user: user, workspace: shared_workspace)
    membership.update!(role: Role.system_default!(slug))
    user
  end

  def editor_for(unit)
    user = membership_with("viewer")
    create(:editor_assignment, user: user, unit: unit)
    user
  end

  # Assigned on a fresh unit, unrelated to whatever record the example is about.
  def editor_actor
    user = membership_with("viewer")
    create(:editor_assignment, user: user, unit: create(:unit, workspace: shared_workspace))
    user
  end

  def expect_admin_only_denial(actor, http_method, request_path, request_params = {})
    sign_in(actor)

    send(http_method, request_path, params: request_params)

    expect(response).to redirect_to(find_a_room_path)
    expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
  end

  def page = Capybara.string(response.body)
end

RSpec.configure do |config|
  config.include SharedWorkspaceRoles, type: :request
end
