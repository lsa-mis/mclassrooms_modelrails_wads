# frozen_string_literal: true

module OnboardingHelpers
  def configure_onboarding(mode = :none)
    allow(TenancyConfig).to receive(:onboarding).and_return(mode)
  end
end

RSpec.configure do |config|
  config.include OnboardingHelpers
end
