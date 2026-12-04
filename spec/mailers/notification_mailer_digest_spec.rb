# frozen_string_literal: true

require "rails_helper"

RSpec.describe NotificationMailer, type: :mailer do
  describe "#digest" do
    def deliver_workspace_invitation_accepted(user)
      invitation = create(:invitation, invitable: create(:workspace),
                          email: user.email_address, invited_by: create(:user))
      WorkspaceInvitationAcceptedNotifier.with(record: invitation).deliver(user)
      user.notifications.last
    end

    def with_preloads(user, notification)
      user.notifications.includes(event: :record).find(notification.id)
    end

    context "subject reflects digest cadence" do
      it "uses the daily subject when cadence is daily" do
        user = user_with_utc_preferences
        notification = deliver_workspace_invitation_accepted(user)

        mail = described_class.digest(user, [ notification ])

        expect(mail.subject).to include("daily")
      end

      it "uses the weekly subject when cadence is weekly" do
        user = user_with_utc_preferences
        set_email_frequency(user, "weekly")
        notification = deliver_workspace_invitation_accepted(user)

        mail = described_class.digest(user, [ notification ])

        expect(mail.subject).to include("weekly")
      end
    end

    context "body content" do
      it "addresses the email to the user" do
        user = user_with_utc_preferences
        notification = deliver_workspace_invitation_accepted(user)

        mail = described_class.digest(user, [ notification ])

        expect(mail.to).to eq([ user.email_address ])
      end

      it "groups notifications under their category heading" do
        user = user_with_utc_preferences
        notification = deliver_workspace_invitation_accepted(user)

        mail = described_class.digest(user, [ notification ])

        # WorkspaceInvitationAcceptedNotifier is workspace_activity category.
        expect(mail.body.encoded).to include(
          I18n.t("notifications.preferences.categories.workspace_activity")
        )
      end

      it "renders each notification's message text" do
        user = user_with_utc_preferences
        notification = deliver_workspace_invitation_accepted(user)
        eager = with_preloads(user, notification)
        expected_text = eager.render_safe_or_placeholder { eager.message }

        mail = described_class.digest(user, [ notification ])

        expect(mail.body.encoded).to include(expected_text)
      end

      it "includes the per-notification destination URL when available" do
        user = user_with_utc_preferences
        notification = deliver_workspace_invitation_accepted(user)
        eager = with_preloads(user, notification)
        expected_url = eager.render_safe_or_placeholder { eager.url }

        mail = described_class.digest(user, [ notification ])

        expect(mail.body.encoded).to include(expected_url)
      end

      it "footer links to the notification-preferences page" do
        user = user_with_utc_preferences
        notification = deliver_workspace_invitation_accepted(user)

        mail = described_class.digest(user, [ notification ])

        expect(mail.body.encoded).to include("notification_preferences")
      end
    end

    # A url body handed a deleted record raises past render_safe_or_placeholder
    # (UrlGenerationError) and would take the whole digest down.
    context "when one notification's record has been deleted" do
      it "still renders the surviving notifications" do
        user = user_with_utc_preferences
        healthy = deliver_workspace_invitation_accepted(user)
        created_workspace = Workspace.create_owned({ name: "Doomed" }, owner: user)
        dead = user.notifications.where(type: "WorkspaceCreatedNotifier::Notification").sole
        # Workspace declares no `dependent:` for activity_logs and the FK
        # blocks the DELETE, so the audit rows go first.
        ActivityLog.where(workspace_id: created_workspace.id).delete_all
        created_workspace.destroy!
        eager = with_preloads(user, healthy)
        expected_text = eager.render_safe_or_placeholder { eager.message }

        mail = described_class.digest(user, [ dead, healthy ])

        expect(mail.body.encoded).to include(expected_text)
        expect(mail.body.encoded).to include(I18n.t("notifications.placeholder"))
      end
    end
  end
end
