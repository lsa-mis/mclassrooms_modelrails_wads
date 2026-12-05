# frozen_string_literal: true

require "rails_helper"

RSpec.describe "A code block in the rich-text editor", type: :system do
  it "highlights its syntax at AAA in both themes" do
    workspace = sign_in_as_workspace_admin("lexxy-code-block-workspace")
    announcement = create(:announcement, workspace: workspace,
      body: %(<pre data-language="ruby">def greet(name)\n  puts "Hello, \#{name}!" # say hi\nend</pre>))
    visit edit_admin_announcement_path(announcement)

    expect(page).to have_css("lexxy-editor .code-token__function", text: "greet")
    expect(page).to have_css("lexxy-editor .code-token__comment", text: "# say hi")
    expect_aaa_in_both_themes(include: "lexxy-editor")
  end
end
