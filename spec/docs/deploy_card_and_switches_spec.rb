# frozen_string_literal: true

require "rails_helper"

RSpec.describe "the deployment card and where the CI switches live" do
  it "names backups and restore on the Backups card" do
    front = YAML.safe_load(guide_page_source("developer/backups")[/\A---\n(.*?)\n---\n/m, 1])

    expect(front["description"]).to match(/back(ing)? up/i)
    expect(front["keywords"].split).to include("backup", "restore")
  end

  it "says once where repository variables are set, and the switches link there" do
    owner = guide_section_text("developer/changing-the-defaults", "How changes ship")

    expect(owner).to include("Settings → Secrets and variables → Actions → Variables")
    expect(guide_section_text("developer/deployment", "6. Deploy from CI")).to include("](changing-the-defaults#how-changes-ship)")
    expect(guide_section_text("developer/releasing", "When a release starts")).to include("](changing-the-defaults#how-changes-ship)")
  end

  it "credits bin/fork with the deploy names" do
    expect(guide_section_text("developer/deployment", "2. Configure `config/deploy.yml`")).to include("`bin/fork` already renamed")
  end
end
