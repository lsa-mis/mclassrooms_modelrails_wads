# frozen_string_literal: true

require "rails_helper"

RSpec.describe NotificationPolicy, type: :policy do
  def notification_for(recipient)
    PasswordChangedNotifier.with(record: recipient).deliver(recipient)
    recipient.notifications.last
  end

  describe "Scope" do
    def resolved_scope_for(user)
      described_class::Scope.new(user, Noticed::Notification.all).resolve
    end

    it "includes the user's own notifications" do
      user = create(:user)
      own_notification = notification_for(user)

      scope = resolved_scope_for(user)

      expect(scope).to include(own_notification)
    end

    it "excludes other users' notifications" do
      user = create(:user)
      foreign_notification = notification_for(create(:user))

      scope = resolved_scope_for(user)

      expect(scope).not_to include(foreign_notification)
    end
  end

  describe "#update?" do
    it "permits the recipient" do
      user = create(:user)
      own_notification = notification_for(user)

      expect(described_class.new(user, own_notification).update?).to be true
    end

    it "denies a non-recipient" do
      user = create(:user)
      foreign_notification = notification_for(create(:user))

      expect(described_class.new(user, foreign_notification).update?).to be false
    end
  end
end
