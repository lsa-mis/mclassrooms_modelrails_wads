require "rails_helper"

RSpec.describe "the release pull request template" do
  def release_pr_template = Rails.root.join(".github/PULL_REQUEST_TEMPLATE/release.md").read

  it "records the commit reviewed on staging" do
    expect(release_pr_template).to match(/reviewed on staging/i)
  end

  it "ships with plain bin/release ship, which finds this PR and the commit staging ran" do
    expect(release_pr_template).to include("```bash\nbin/release ship\n```")
  end

  it "spells the ship command's commit the same way in the script, the template and the guide" do
    script = Rails.root.join("bin/release").read
    spellings = [ script, release_pr_template, guide_page_source("developer/releasing") ].flat_map { |text| text.scan(/ship <[^>]+> (<[^>]+>)/).flatten }

    expect(spellings.uniq).to eq([ "<commit reviewed on staging>" ])
  end

  it "says Then for the next step, so it can't be read as the next branch" do
    expect(Rails.root.join("bin/release").read).not_to match(/say\("Next:/)
  end

  it "calls the release branch release/<name>, as the guide does" do
    forking = guide_page_source("developer/forking")

    expect([ release_pr_template, forking ]).to all(satisfy { |text| !text.include?("release/<date>") })
  end

  it "lists what was held back, so next can restore it after the merge-back" do
    expect(release_pr_template).to match(/held back/i)
  end

  it "is filled in by bin/release cut, which the guide names" do
    expect(release_pr_template).to include("<!-- bin/release cut fills this")
    expect(guide_page_source("developer/releasing")).to include("bin/release cut")
  end

  it "says how to switch a ruleset off in an emergency, and back on" do
    expect(guide_page_source("developer/releasing")).to include("enforcement=disabled").and include("bin/branch-rules")
  end
end
