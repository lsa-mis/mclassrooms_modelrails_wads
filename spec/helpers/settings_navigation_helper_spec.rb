require "rails_helper"

RSpec.describe SettingsNavigationHelper, type: :helper do
  # A helper spec has no request for current_page? to read, so it is stubbed.
  def view_new_workspace_as(*traits)
    workspace = create(:workspace)
    user = create(:user)
    create(:membership, *traits, user: user, workspace: workspace)
    allow(Current).to receive_messages(user: user, workspace: workspace)
    allow(helper).to receive(:current_page?).and_return(false)
  end

  it "names every item with the words it shows (WCAG 2.5.3 Label in Name)" do
    view_new_workspace_as(:owner)

    items = helper.workspace_settings_nav_items + helper.identity_settings_nav_items

    items.select { |item| item[:aria_label] }.each do |item|
      expect(item[:aria_label]).to contain_visible_text(item[:label])
    end
  end

  describe "#workspace_settings_nav_items" do
    it "returns Profile, Members, Limits & Plan for an owner" do
      view_new_workspace_as(:owner)

      labels = helper.workspace_settings_nav_items.map { |i| i[:label] }

      expect(labels).to eq([
        I18n.t("settings.sidebar.items.profile"),
        I18n.t("settings.sidebar.items.members"),
        I18n.t("settings.sidebar.items.limits_and_plan")
      ])
    end

    it "each item carries href + icon and gating is applied (no Limits & Plan for a member)" do
      view_new_workspace_as

      items = helper.workspace_settings_nav_items

      expect(items).to all(include(:href, :icon))
      labels = items.map { |i| i[:label] }
      expect(labels).not_to include(I18n.t("settings.sidebar.items.limits_and_plan"))
    end
  end

  describe "#identity_settings_nav_items" do
    it "returns the account items in order" do
      allow(helper).to receive(:current_page?).and_return(false)

      labels = helper.identity_settings_nav_items.map { |i| i[:label] }

      expect(labels).to eq([
        I18n.t("settings.sidebar.items.profile"),
        I18n.t("settings.sidebar.items.notifications"),
        I18n.t("settings.sidebar.items.security"),
        I18n.t("settings.sidebar.items.passkeys"),
        I18n.t("settings.sidebar.items.invitation_blocks"),
        I18n.t("settings.sidebar.items.sessions"),
        I18n.t("settings.sidebar.items.appearance")
      ])
    end
  end
end
