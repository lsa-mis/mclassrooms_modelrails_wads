# frozen_string_literal: true

module AccessRequestHelpers
  def configure_invite_only_signup(access_requests: true)
    allow(Rails.configuration.x.signup).to receive(:mode).and_return(:invite_only)
    allow(Rails.configuration.x.signup).to receive(:access_requests).and_return(access_requests)
  end
end

RSpec.configure do |config|
  config.include AccessRequestHelpers
end
