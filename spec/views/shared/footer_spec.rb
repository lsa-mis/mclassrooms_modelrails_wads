require "rails_helper"

RSpec.describe "shared/_footer", type: :view do
  describe "structure" do
    it "renders a footer landmark" do
      render "shared/footer"

      expect(rendered).to have_css("footer")
    end

    it "renders the site logo link to root" do
      render "shared/footer"

      expect(rendered).to have_link(href: "/")
    end

    it "renders a centered copyright row with the current year" do
      render "shared/footer"

      expect(rendered).to have_css("p.text-center", text: Date.current.year.to_s)
      expect(rendered).to have_css("p.text-center", text: I18n.t("footer.copyright"))
    end

    it "includes an aria-hidden vertical divider between nav clusters" do
      render "shared/footer"

      expect(rendered).to have_css("div.border-l.border-border[aria-hidden='true']", visible: :all)
    end

    it "includes a horizontal rule divider between the two rows" do
      render "shared/footer"

      expect(rendered).to have_css("div.border-t.border-border")
    end

    it "mounts the footer Stimulus controller on the footer element" do
      render "shared/footer"

      expect(rendered).to have_css("footer[data-controller='footer']")
    end
  end

  describe "Product cluster" do
    def product_nav
      "nav[aria-label='#{I18n.t('footer.aria.product')}']"
    end

    it "is a nav landmark with the correct aria-label" do
      render "shared/footer"

      expect(rendered).to have_css(product_nav)
    end

    it "contains the About link" do
      render "shared/footer"

      expect(rendered).to have_css("#{product_nav} a", text: I18n.t("footer.about"))
    end

    it "contains the Docs link" do
      render "shared/footer"

      expect(rendered).to have_css("#{product_nav} a", text: I18n.t("footer.docs"))
    end
  end

  describe "Legal cluster" do
    def legal_nav
      "nav[aria-label='#{I18n.t('footer.aria.legal')}']"
    end

    it "is a nav landmark with the correct aria-label" do
      render "shared/footer"

      expect(rendered).to have_css(legal_nav)
    end

    it "contains the Privacy link" do
      render "shared/footer"

      expect(rendered).to have_css("#{legal_nav} a", text: I18n.t("footer.privacy"))
    end

    it "contains the Contact link" do
      render "shared/footer"

      expect(rendered).to have_css("#{legal_nav} a", text: I18n.t("footer.contact"))
    end

    it "contains a Cookie settings button wired to footer#reopenCookies" do
      render "shared/footer"

      expect(rendered).to have_css(
        "#{legal_nav} button[data-action*='click->footer#reopenCookies']",
        text: I18n.t("footer.cookie_settings")
      )
    end

    it "gives the Cookie settings button an accessible label and does not promise a dialog" do
      render "shared/footer"

      expect(rendered).to have_css(
        "#{legal_nav} button[data-action*='click->footer#reopenCookies']",
        text: I18n.t("footer.cookie_settings")
      )
      expect(rendered).not_to have_css(
        "#{legal_nav} button[aria-haspopup='dialog']"
      )
    end

    it "meets AAA target-size by applying --form-input-height to interactive elements" do
      render "shared/footer"

      # min-h-input is the one spelling (#1105).
      expect(rendered).to have_css("#{legal_nav} a.min-h-input", count: 2)
      expect(rendered).to have_css("#{legal_nav} button.min-h-input", count: 1)
    end
  end
end
