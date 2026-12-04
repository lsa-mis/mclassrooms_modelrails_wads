require "rails_helper"

RSpec.describe "Notification Turbo Stream broadcasts" do
  it "broadcasts the v2 trio (avatar dot + hamburger dot + user-menu count row) to each recipient on event commit" do
    user = create(:user)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

    PasswordChangedNotifier.with(record: user).deliver(user)

    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
      [ a_kind_of(User), :notifications ],
      target: "notifications_indicator_avatar",
      partial: "shared/notifications_indicator",
      locals: hash_including(summary: hash_including(:count, :severity), surface: :avatar)
    )
    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
      [ a_kind_of(User), :notifications ],
      target: "notifications_indicator_hamburger",
      partial: "shared/notifications_indicator",
      locals: hash_including(summary: hash_including(:count, :severity), surface: :hamburger)
    )
    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
      [ a_kind_of(User), :notifications ],
      target: "notifications_menu_count_frame",
      partial: "shared/user_menu_notifications_row",
      locals: hash_including(user: a_kind_of(User), summary: hash_including(:count, :severity))
    )
  end

  it "broadcasts all four surfaces once per recipient when fanned out" do
    user = create(:user)
    other = create(:user)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

    PasswordChangedNotifier.with(record: user).deliver([ user, other ])

    # 2 recipients x (avatar dot, hamburger dot, menu count, aria-live).
    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).exactly(8).times
  end

  # Badge surfaces follow the notification rows, never the dispatch (#928). The other
  # user's row makes the hook's event_id scope load-bearing.
  it "skips broadcasts for a dispatch whose recipients all gated out" do
    user = create(:user)
    workspace = user.personal_workspace
    prefs = create(:user_preferences, user: user)
    types = prefs.notification_preferences["notification_types"].deep_dup
    types["billing"] = false
    prefs.update!(notification_preferences: prefs.notification_preferences.merge("notification_types" => types))
    # Not a vacuous pass: the owner is a candidate, so the preference gate does the refusing.
    expect(workspace.owners).to eq([ user ])
    other = create(:user)
    PasswordChangedNotifier.with(record: other).deliver(other)
    event = WorkspaceCapacityApproachingNotifier.with(record: workspace, metric: "members", current: 8, limit: 10)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

    result = nil
    expect { result = event.deliver(nil) }.not_to change(Noticed::Event, :count)

    expect(result).to eq :skipped
    expect(Turbo::StreamsChannel).not_to have_received(:broadcast_update_to)
  end

  # Saving without `deliver` reaches the hook's empty-recipients guard. Only a User.where
  # spy fails without that guard: an empty IN issues no SQL and broadcasts nothing.
  it "loads no users for an event row that carries no notification rows" do
    user = create(:user)
    event = PasswordChangedNotifier.with(record: user, removed: false)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)
    allow(User).to receive(:where).and_call_original

    expect { event.save! }.to change(Noticed::Event, :count).by(1)

    expect(Noticed::Notification.where(event_id: event.id)).to be_empty
    expect(User).not_to have_received(:where)
    expect(Turbo::StreamsChannel).not_to have_received(:broadcast_update_to)
  end

  it "swallows broadcast adapter errors so notification creation isn't blocked" do
    user = create(:user)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to).and_raise(StandardError, "cable down")

    expect {
      PasswordChangedNotifier.with(record: user).deliver(user)
    }.not_to raise_error
  end

  # Swallowing is deliberate, but the failure must still reach error tracking.
  it "logs + reports broadcast errors so silent failures reach error tracking" do
    user = create(:user)
    error = StandardError.new("cable down")
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to).and_raise(error)
    allow(Rails.logger).to receive(:warn)
    allow(Rails.error).to receive(:report)

    PasswordChangedNotifier.with(record: user).deliver(user)

    expect(Rails.logger).to have_received(:warn).with(/cable down/).at_least(:once)
    expect(Rails.error).to have_received(:report).with(error, hash_including(handled: true)).at_least(:once)
  end

  it "broadcasts an aria-live announcement update to the recipient" do
    user = create(:user)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

    PasswordChangedNotifier.with(record: user).deliver(user)

    # #926: a danger-severity arrival is named and assertive; nothing generic.
    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
      [ a_kind_of(User), :notifications ],
      target: "notifications-live-assertive",
      content: I18n.t("notifications.bell.arrival_announcement_with_severity",
                      phrase: I18n.t("notifications.severity_phrase.danger"))
    )
  end

  it "announces an info-severity arrival politely, naming its severity (#926)" do
    user = create(:user)
    workspace = create(:workspace)
    membership = create(:membership, user: user, workspace: workspace)
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

    WorkspaceRoleChangedNotifier.with(record: membership).deliver(user)

    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).with(
      [ a_kind_of(User), :notifications ],
      target: "notifications-live",
      content: I18n.t("notifications.bell.arrival_announcement_with_severity",
                      phrase: I18n.t("notifications.severity_phrase.info"))
    )
  end
end
