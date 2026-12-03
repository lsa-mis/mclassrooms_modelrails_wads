require "rails_helper"

# End-to-end coverage of the audience-scoped notification docs:
#   - app/docs/user/notifications.md      → /docs/user/notifications
#   - app/docs/developer/notifications.md → /docs/developer/notifications
#
# Under path-based audience routing (markdowndocs ~> 0.9), each doc lives in
# its mode subdirectory and is served at a stable /docs/:mode/:slug URL. The
# mode switcher controls which variant appears on the /docs index, but both
# URLs are always directly accessible.
#
# These specs verify:
#   1. Each doc renders correctly at its scoped URL.
#   2. The /docs index respects mode isolation — only the active mode's
#      notifications doc appears; the other mode's doc is hidden.
RSpec.describe "Docs notifications audience filter", type: :system do
  def sign_in_reader_in_mode(docs_mode)
    reader = create(:user)
    reader.create_preferences!
    sign_in_via_form(reader)
    reader.preferences.update!(docs_mode: docs_mode)
  end

  describe "user mode" do
    it "renders user/notifications.md at its scoped URL" do
      sign_in_reader_in_mode("user")

      visit "/docs/user/notifications"
      expect(page).to have_css("article", text: /Notifications/i)
      # Confirms the user-facing doc (not the technical reference) is shown
      expect(page).to have_no_css("article", text: /Notifications — Technical Reference/i)
    end

    it "lists the user notifications doc on the index and hides the developer one" do
      sign_in_reader_in_mode("user")

      visit "/docs"
      # The card link text is the doc's H1 title — stable across prose edits
      expect(page).to have_link("Notifications", exact: true)
      expect(page).to have_no_link("Notifications — Technical Reference")
    end
  end

  describe "developer mode" do
    it "renders developer/notifications.md at its scoped URL" do
      sign_in_reader_in_mode("developer")

      visit "/docs/developer/notifications"
      expect(page).to have_css("article", text: /Notifications — Technical Reference/i)
    end

    it "does not show the user-facing copy at the developer URL" do
      sign_in_reader_in_mode("developer")

      visit "/docs/developer/notifications"
      expect(page).to have_css("article h1", text: /Notifications — Technical Reference/i)
      # Anchored on the user doc's H1 title — stable across prose edits.
      # Regex anchors ensure "Notifications — Technical Reference" does not
      # trigger a false positive against the bare "Notifications" pattern.
      expect(page).to have_no_css("article h1", text: /\ANotifications\z/)
    end

    it "lists the developer notifications doc on the index and hides the user one" do
      sign_in_reader_in_mode("developer")

      visit "/docs"
      # The card link text is the doc's H1 title — stable across prose edits
      expect(page).to have_link("Notifications — Technical Reference")
      expect(page).to have_no_link("Notifications", exact: true)
    end
  end
end
