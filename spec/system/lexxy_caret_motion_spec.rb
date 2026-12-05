# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The rich-text editor's block caret", type: :system do
  def sign_in_as_admin(slug)
    workspace = create(:workspace, slug: slug, personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    admin = create(:user)
    Membership.find_by!(user: admin, workspace: workspace).update!(role: Role.system_default!("admin"))
    sign_in_via_form(admin)
    workspace
  end

  def caret_animation
    page.evaluate_script(<<~JS)
      (() => {
        const caret = document.createElement("div");
        caret.setAttribute("data-lexical-cursor", "true");
        caret.contentEditable = "false";
        document.querySelector("lexxy-editor .lexxy-editor__content").append(caret);
        const name = getComputedStyle(caret).animationName;
        caret.remove();
        return name;
      })()
    JS
  end

  it "blinks, and holds still under Reduce Motion" do
    sign_in_as_admin("lexxy-caret-workspace")
    visit new_admin_announcement_path(slot: "home_page")
    expect(page).to have_css("lexxy-editor .lexxy-editor__content")
    expect(caret_animation).to eq("blink")

    cdp_emulate_reduced_motion
    expect(caret_animation).to eq("none")
  end
end
