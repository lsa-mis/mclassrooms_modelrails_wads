require "rails_helper"

RSpec.describe "shared/_confirm_dialog", type: :view do
  def render_dialog(**options)
    defaults = {
      title: "Delete Item",
      message: "This cannot be undone.",
      confirm_text: "Delete",
      confirm_url: "/items/1",
      confirm_method: :delete,
      variant: :danger
    }
    render(layout: "shared/confirm_dialog", locals: defaults.merge(options)) { "" }
  end

  describe "structure" do
    # Focus lands on Close, and the message is announced then only if
    # aria-describedby points at it.
    it "renders as an alert dialog whose accessible description is the message" do
      render_dialog

      expect(rendered).to have_css("dialog[role='alertdialog'][aria-describedby]")
      dialog = Capybara.string(rendered).find("dialog")
      expect(rendered).to have_css("##{dialog['aria-describedby']}", text: "This cannot be undone.")
    end

    it "shows the title" do
      render_dialog

      expect(rendered).to have_selector(:element, "h2", text: "Delete Item")
    end

    it "shows the message" do
      render_dialog

      expect(rendered).to have_text("This cannot be undone.")
    end

    it "has a cancel button that closes the modal" do
      render_dialog

      expect(rendered).to have_css("button[data-action='click->modal#close']", text: I18n.t("modals.cancel"))
    end

    it "has a confirm form posting to the correct URL" do
      render_dialog

      expect(rendered).to have_css("form[action='/items/1']")
    end

    it "has a confirm button with the correct text" do
      render_dialog

      expect(rendered).to have_css("form button[type='submit']", text: "Delete").or(
        have_css("form input[type='submit'][value='Delete']")
      )
    end
  end

  describe "danger variant" do
    it "shows the warning icon" do
      render_dialog(variant: :danger)

      expect(rendered).to have_css(".text-danger-icon svg")
    end

    it "uses the .btn-danger component on the confirm button" do
      render_dialog(variant: :danger)

      expect(rendered).to have_css("form button[type='submit'].btn-danger, form input[type='submit'].btn-danger")
    end
  end

  describe "default variant" do
    it "shows the info icon" do
      render_dialog(variant: :default)

      expect(rendered).to have_css(".text-info-icon svg")
    end

    it "uses the .btn-primary component on the confirm button" do
      render_dialog(variant: :default)

      expect(rendered).to have_css("form button[type='submit'].btn-primary, form input[type='submit'].btn-primary")
    end
  end

  describe "custom options" do
    it "uses custom cancel text" do
      render_dialog(cancel_text: "Never mind")

      expect(rendered).to have_button("Never mind")
    end

    it "uses custom id" do
      render_dialog(id: "delete-confirm")

      expect(rendered).to have_css("dialog#delete-confirm")
    end

    # UI::DialogComponent caps an alertdialog at max-w-md whatever the size, so
    # the partial passes none.
    it "renders at the component's alertdialog width" do
      render_dialog

      expect(rendered).to have_css("[data-modal-target='panel'].max-w-md")
    end
  end

  describe "accessibility" do
    # .btn-* carries the 44px AAA floor (--form-input-height), so assert the
    # component class rather than the utilities it @applies.
    it "cancel button uses .btn-secondary (44px touch target via --form-input-height)" do
      render_dialog

      expect(rendered).to have_css("button.btn-secondary", text: I18n.t("modals.cancel"))
    end

    it "confirm button uses a .btn-* component (44px touch target via --form-input-height)" do
      render_dialog

      expect(rendered).to have_css("form .btn-danger, form .btn-primary", text: "Delete")
    end

    it "modal has aria-labelledby" do
      render_dialog

      expect(rendered).to have_css("dialog[aria-labelledby]")
    end
  end
end
