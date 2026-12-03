# frozen_string_literal: true

# Request specs: a new user is signed in, creates a project in their onboarded workspace, and comes back with both.
module ProjectCreatorHelpers
  def sign_in_project_creator
    user = create(:user)
    sign_in(user)
    workspace = user.workspaces.sole
    [ user, workspace, create(:project, workspace: workspace, created_by: user) ]
  end
end

RSpec.configure do |config|
  config.include ProjectCreatorHelpers, type: :request
end
