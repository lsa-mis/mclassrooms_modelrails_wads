# frozen_string_literal: true

# Signs in a client who holds access to one project and returns that project.
module ClientAreaHelpers
  def sign_in_client_with_project
    client = create(:user)
    access = create(:client_access, user: client)
    sign_in(client)
    access.project
  end
end

RSpec.configure do |config|
  config.include ClientAreaHelpers
end
