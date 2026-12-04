# frozen_string_literal: true

require "rails_helper"

RSpec.describe "the user guide's people tasks" do
  it "titles the invitations page by what the reader is doing" do
    expect(guide_page_source("user/invitations")).to start_with("---\ntitle: Accept an Invitation\n")
  end
end
