# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The rich-text editor's block caret", type: :system do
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
    sign_in_as_workspace_admin("lexxy-caret-workspace")
    visit new_admin_announcement_path(slot: "home_page")
    expect(page).to have_css("lexxy-editor .lexxy-editor__content")
    expect(caret_animation).to eq("blink")

    cdp_emulate_reduced_motion
    expect(caret_animation).to eq("none")
  end
end
