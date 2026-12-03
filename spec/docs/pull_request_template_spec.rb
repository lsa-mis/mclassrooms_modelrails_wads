require "rails_helper"

RSpec.describe "the pull request template" do
  def pull_request_template = Rails.root.join(".github/PULL_REQUEST_TEMPLATE.md").read

  def releasing_guide = guide_page_source("developer/releasing")

  it "asks which unreleased PRs this one depends on, so they come out of a release together" do
    expect(pull_request_template).to include("Depends on")
  end

  it "asks for what the specs can't show" do
    expect(pull_request_template).to include("## What the specs can't show")
    expect(releasing_guide).to include("What the specs can't show")
  end

  it "asks for the PR's changelog entry as a file of its own in changelog.d" do
    expect(pull_request_template).to include("`changelog.d/`")
  end

  it "asks the author to keep the PR removable from a release" do
    expect(pull_request_template).to match(/removable/i)
    expect(releasing_guide).to include("### Keep each PR removable")
  end

  it "keeps the checklist in one list" do
    checklist = pull_request_template[/^## Checklist\n\n(.*?)(?=\n## )/m, 1]

    expect(checklist.strip).not_to include("\n\n")
  end

  it "keeps the guide asking for one story per PR, so each is easy to check and to pull out" do
    expect(releasing_guide).to include("**One story per PR.**")
  end
end
