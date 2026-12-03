# frozen_string_literal: true

require "rails_helper"

RSpec.describe "the user guide's people tasks" do
  it "names the roles that see every project, from the roles that really hold manage_workspace" do
    see_all = Role::SYSTEM_DEFAULTS.select { |_, role| role[:permissions]["manage_workspace"] }.map { |_, role| role[:name] }
    others = Role::SYSTEM_DEFAULTS.map { |_, role| role[:name] } - see_all
    answer = guide_section_text("user/projects", "Who sees which projects")

    expect(see_all).to eq([ "Owner" ])
    expect(answer).to include("Owners see every")
    others.each { |name| expect(answer).to include(name) }
  end

  it "answers inviting a colleague and removing someone who left as tasks, linked to project visibility" do
    invite = guide_section_text("user/workspaces", "Invite a colleague")

    expect(invite).to include("](/docs/user/projects#who-sees-which-projects)")
    expect(guide_section_text("user/workspaces", "Remove someone who left")).to include("Deactivate")
    expect(guide_section_text("user/projects", "Remove someone from one project only")).to include("still a member of the")
  end

  it "titles the invitations page by what the reader is doing" do
    expect(guide_page_source("user/invitations")).to start_with("---\ntitle: Accept an Invitation\n")
  end
end
