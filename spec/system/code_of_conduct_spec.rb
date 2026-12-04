require "rails_helper"

RSpec.describe "Agreeing to the code of conduct", type: :system do
  it "meets someone with the words as soon as they sign in, and lets them in once they agree" do
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    member = create(:user)

    visit magic_link_callback_path(token: MagicLinkToken.create_for_email(member.email_address))
    click_button I18n.t("magic_link_callbacks.confirm.sign_in_button")

    expect(page).to have_selector(:element, "h1", text: I18n.t("code_of_conducts.show.title"))
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")

    click_button I18n.t("code_of_conducts.show.agree")

    expect(page).to have_text(I18n.t("code_of_conducts.update.agreed"))
    expect(member.reload.accepted_code_of_conduct?).to be(true)
  end

  it "lets a visitor read the words on a phone, footer link and all, without sideways scrolling" do
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)

    with_viewport(ResponsiveViewport::PHONE) do
      visit code_of_conduct_path

      expect(page).to have_css("footer a", text: I18n.t("code_of_conducts.show.title"))
      widths = page.evaluate_script("[document.documentElement.scrollWidth, document.documentElement.clientWidth]")
      expect(widths.first).to be <= widths.last
      expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")
    end
  end
end
