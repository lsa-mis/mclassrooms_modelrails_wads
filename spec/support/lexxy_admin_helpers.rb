# frozen_string_literal: true

module LexxyAdminHelpers
  def sign_in_as_workspace_admin(slug)
    workspace = create(:workspace, slug: slug, personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    admin = create(:user)
    Membership.find_by!(user: admin, workspace: workspace).update!(role: Role.system_default!("admin"))
    sign_in_via_form(admin)
    workspace
  end
end

RSpec.configure { |config| config.include LexxyAdminHelpers, type: :system }
