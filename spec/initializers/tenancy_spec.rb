require "rails_helper"

# Each example loads the initializer again under the setting it checks and
# restores the real configuration, since the boot-time run already passed.
RSpec.describe "config/initializers/tenancy.rb" do
  def load_initializer_with(**settings)
    tenancy = Rails.configuration.x.tenancy
    original = settings.keys.index_with { |key| tenancy[key] }
    settings.each { |key, value| tenancy[key] = value }
    load Rails.root.join("config/initializers/tenancy.rb")
  ensure
    original.each { |key, value| tenancy[key] = value }
  end

  it "boots under each onboarding preset" do
    expect { load_initializer_with(onboarding: :personal) }.not_to raise_error
    expect { load_initializer_with(onboarding: :none) }.not_to raise_error
    expect { load_initializer_with(onboarding: :shared, shared_workspace_slug: "team") }.not_to raise_error
  end

  it "refuses an unknown onboarding preset, naming the setting" do
    expect { load_initializer_with(onboarding: :bogus) }
      .to raise_error(RuntimeError, /Invalid WORKSPACE_ON_SIGNUP: :bogus/)
  end

  it "refuses an unknown workspace-creation setting" do
    expect { load_initializer_with(workspace_creation: :sometimes) }
      .to raise_error(RuntimeError, /Invalid TENANCY_WORKSPACE_CREATION: :sometimes/)
  end

  it "requires a shared workspace slug under the shared preset" do
    expect { load_initializer_with(onboarding: :shared, shared_workspace_slug: "") }
      .to raise_error(RuntimeError, /TENANCY_SHARED_WORKSPACE_SLUG is required/)
  end
end
