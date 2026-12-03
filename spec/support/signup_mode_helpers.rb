# frozen_string_literal: true

# Sets the instance signup mode (:open or :invite_only) for the example that calls it.
module SignupModeHelpers
  def stub_signup_mode(mode)
    allow(Rails.configuration.x.signup).to receive(:mode).and_return(mode)
  end
end

RSpec.configure do |config|
  config.include SignupModeHelpers
end
