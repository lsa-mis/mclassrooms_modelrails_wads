# frozen_string_literal: true

require "rails_helper"

RSpec.describe "the before-you-push page" do
  it "names every pre-push check Lefthook can report, so a refused push leads somewhere" do
    pre_push_jobs = YAML.load_file(Rails.root.join("lefthook.yml")).dig("pre-push", "commands").keys
    source = guide_page_source("developer/before-you-push")

    expect(pre_push_jobs.size).to be >= 10

    missing = pre_push_jobs.reject { |job| source.include?("`#{job}`") }
    expect(missing).to be_empty, "pre-push checks the page doesn't name: #{missing.join(', ')}"
  end

  it "shows how to rerun one check by itself" do
    source = guide_page_source("developer/before-you-push")

    expect(source).to include("lefthook run pre-push --job")
  end

  it "says a page no system spec visits is not audited" do
    source = guide_page_source("developer/before-you-push")

    expect(source).to include("bin/test-plan --run", "axe", "system spec")
  end

  it "is linked from the pre-push section of Local Development and from Common Tasks" do
    expect(guide_page_source("developer/local-development")).to include("](/docs/developer/before-you-push)")
    expect(guide_page_source("developer/common-tasks")).to include("](/docs/developer/before-you-push#")
  end
end
