require "rails_helper"

RSpec.describe "Header", type: :request do
  def sign_in_user_with_unread_notification
    user = create(:user)
    sign_in(user)
    PasswordChangedNotifier.with(record: user).deliver(user)
    user
  end

  def sign_in_user_with_no_notifications
    user = create(:user)
    sign_in(user)
    # sign_in fires SignInFromNewDeviceNotifier; clear it to see the empty indicator.
    user.notifications.destroy_all
    user
  end

  describe "sync history link" do
    it "reaches an editor from the header, in the desktop bar and the mobile menu" do
      workspace = stub_shared_workspace("header-sync-workspace")
      sign_in(editor_for(create(:unit, workspace:)))

      get find_a_room_path

      expect(page).to have_link(I18n.t("navigation.sync_runs"), href: admin_sync_runs_path, count: 2)
    end

    it "is not offered to a viewer" do
      stub_shared_workspace("header-sync-workspace")
      sign_in(membership_with("viewer"))

      get find_a_room_path

      expect(page).to have_no_link(href: admin_sync_runs_path)
    end

    it "is left to the admin menu for an admin" do
      stub_shared_workspace("header-sync-workspace")
      sign_in(membership_with("admin"))

      get find_a_room_path

      expect(page).to have_link(I18n.t("navigation.admin.sync_runs"), href: admin_sync_runs_path, visible: :all)
      expect(page).to have_no_link(I18n.t("navigation.sync_runs"), exact: true, href: admin_sync_runs_path, class: "md:flex")
    end
  end

  describe "hamburger button (mobile menu trigger)" do
    context "authenticated user with unread notifications" do
      it "has class `relative` so the absolutely-positioned indicator anchors to the button" do
        sign_in_user_with_unread_notification

        get workspaces_path

        doc = Nokogiri::HTML(response.body)
        button = doc.at_css('button[data-mobile-menu-target="button"]')
        expect(button).not_to be_nil, "hamburger button missing from header"
        expect(button["class"]).to match(/\brelative\b/)
      end

      it "renders the notifications_indicator_hamburger turbo-frame inside the button" do
        sign_in_user_with_unread_notification

        get workspaces_path

        doc = Nokogiri::HTML(response.body)
        button = doc.at_css('button[data-mobile-menu-target="button"]')
        expect(button.at_css('turbo-frame[id="notifications_indicator_hamburger"]')).not_to be_nil
      end

      it "renders the indicator dot with danger severity inside the hamburger frame" do
        sign_in_user_with_unread_notification

        get workspaces_path

        doc = Nokogiri::HTML(response.body)
        frame = doc.at_css('turbo-frame[id="notifications_indicator_hamburger"]')
        dot = frame.at_css('[data-severity="danger"]')
        expect(dot).not_to be_nil
        expect(dot["class"]).to match(/bg-danger-strong/)
      end
    end

    context "authenticated user with NO unread notifications" do
      it "renders the frame but no visible dot inside it (stable broadcast target)" do
        sign_in_user_with_no_notifications

        get workspaces_path

        doc = Nokogiri::HTML(response.body)
        frame = doc.at_css('turbo-frame[id="notifications_indicator_hamburger"]')
        expect(frame).not_to be_nil
        expect(frame.at_css('[data-severity]')).to be_nil
      end
    end

    context "unauthenticated user" do
      it "does not render the notifications indicator frame" do
        get new_session_path

        doc = Nokogiri::HTML(response.body)
        expect(doc.at_css('turbo-frame[id="notifications_indicator_hamburger"]')).to be_nil
      end
    end
  end
end
