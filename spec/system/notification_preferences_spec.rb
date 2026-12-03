require "rails_helper"

RSpec.describe "Notification preferences", type: :system do
  def sign_in_with_preferences
    user = create(:user, password: "SecureP@ssw0rd123!")
    sign_in_via_form(user)
    user.preferences!.update!(timezone: "America/New_York") # one row, never a racing second (#884)
    # Sign-in dispatches a SignInFromNewDeviceNotifier; clearing keeps the
    # bell-tooltip DND test deterministic about the unread count.
    user.notifications.destroy_all
    user
  end

  describe "page render (four-card layout)" do
    it "renders the page heading" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      expect(page).to have_selector(:element, "h1", text: I18n.t("settings.pages.notifications.h1"))
    end

    it "renders Card 1: Notification Types with 5 rows + security 'Always on' badge" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      expect(page).to have_selector(:element, "h2", text: I18n.t("notifications.preferences.notification_types.heading"))
      # 5 type toggles (security disabled-but-rendered + 4 user-toggleable).
      checkboxes = all('input[type="checkbox"][name^="notification_preferences[notification_types]"]', visible: :all)
      expect(checkboxes.size).to eq(5)
      # Security row is disabled and shows the always-on reassurance.
      expect(page).to have_css(
        'input[type="checkbox"][name="notification_preferences[notification_types][security]"][aria-disabled="true"]',
        visible: :all
      )
      expect(page).to have_text(I18n.t("notifications.preferences.notification_types.always_on"))
    end

    it "renders Card 2: Delivery Method with in_app + email rows + frequency select" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      expect(page).to have_selector(:element, "h2", text: I18n.t("notifications.preferences.delivery_methods.heading"))
      expect(page).to have_css(
        'input[type="checkbox"][name="notification_preferences[delivery_methods][in_app][enabled]"]',
        visible: :all
      )
      expect(page).to have_css(
        'input[type="checkbox"][name="notification_preferences[delivery_methods][email][enabled]"]',
        visible: :all
      )
      # Email row has the frequency select with the three valid options.
      expect(page).to have_css(
        'select[name="notification_preferences[delivery_methods][email][frequency]"]',
        visible: :all
      )
      # This is a raw <select> (not the form builder), so it carries the `ui-select`
      # hook directly — proving the customizable-select picker styling reaches the
      # real page, not just builder selects / UI::Select.
      expect(page).to have_css("select#email-frequency.ui-select", visible: :all)
      %w[instant daily weekly].each do |freq|
        expect(page).to have_css(
          %Q(select[name="notification_preferences[delivery_methods][email][frequency]"] option[value="#{freq}"]),
          visible: :all
        )
      end
    end

    it "renders Card 3: Quiet Hours with toggle + start/end time inputs + day picker + reassurance text" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      expect(page).to have_selector(:element, "h2", text: I18n.t("notifications.preferences.quiet_hours.heading"))
      expect(page).to have_css(
        'input[type="checkbox"][name="notification_preferences[quiet_hours][enabled]"]',
        visible: :all
      )
      expect(page).to have_css(
        'input[type="time"][name="notification_preferences[quiet_hours][start]"]',
        visible: :all
      )
      expect(page).to have_css(
        'input[type="time"][name="notification_preferences[quiet_hours][end]"]',
        visible: :all
      )
      # Per-weekday day picker: 7 checkboxes (one per day) + 1 hidden empty
      # sentinel so the array param is always submitted = 8 total inputs
      # under the `active_days[]` name.
      day_checkboxes = all(
        'input[name="notification_preferences[quiet_hours][active_days][]"]',
        visible: :all
      )
      expect(day_checkboxes.size).to eq(8)
      # Hidden sentinel (empty value) ensures unchecking-all submits as [""].
      expect(page).to have_css(
        'input[type="hidden"][name="notification_preferences[quiet_hours][active_days][]"][value=""]',
        visible: :all
      )
      # All 7 day-name checkboxes by value.
      %w[monday tuesday wednesday thursday friday saturday sunday].each do |day|
        expect(page).to have_css(
          %Q(input[type="checkbox"][name="notification_preferences[quiet_hours][active_days][]"][value="#{day}"]),
          visible: :all
        )
      end
      # Fixed reassurance text (decision #6: NOT a toggle, just a guarantee).
      expect(page).to have_text(I18n.t("notifications.preferences.quiet_hours.security_reassurance"))
    end

    it "renders Card 4: Advanced with the retention dropdown" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      expect(page).to have_selector(:element, "h2", text: I18n.t("notifications.preferences.advanced.heading"))
      expect(page).to have_css(
        'select[name="notification_preferences[retention_days]"]',
        visible: :all
      )
    end
  end

  describe "auto-save flow" do
    it "flips quiet_hours.enabled when the toggle is clicked and persists" do
      user = sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      expect(user.preferences.notification_preferences.dig("quiet_hours", "enabled")).to eq(false)

      quiet_hours_input = find(:field, name: "notification_preferences[quiet_hours][enabled]", visible: :all)
      find(:label, for: quiet_hours_input[:id], match: :first, visible: :all).click

      # The PATCH response announces the save into the page-level live region
      # (update.turbo_stream.erb). Waiting on that synchronizes with the round
      # trip at the suite's budget and names what is missing when it fails;
      # a stopwatch around a database poll did neither (#945).
      expect(page).to have_css("#notifications-live",
        text: I18n.t("notifications.preferences.update.saved_announcement"), visible: :all)
      expect(user.preferences.reload.notification_preferences.dig("quiet_hours", "enabled")).to eq(true)
    end

    # The day chips carry one auto-submit action on the form rather than one per
    # chip: `change` bubbles and the controller resolves the form from
    # event.target. Nothing else proves a chip click reaches the server, so
    # without this the wiring could be dropped and only the warning tests —
    # which are pure client-side — would still pass.
    it "persists a day chip when it is clicked" do
      user = sign_in_with_preferences
      user.preferences!.update!(
        notification_preferences: user.preferences.notification_preferences.merge(
          "quiet_hours" => { "enabled" => true, "active_days" => %w[monday] }
        )
      )
      visit edit_settings_notification_preferences_path

      tuesday = find(
        'input[type="checkbox"][name="notification_preferences[quiet_hours][active_days][]"][value="tuesday"]',
        visible: :all
      )
      find(:label, for: tuesday[:id]).click

      expect(page).to have_css("#notifications-live",
        text: I18n.t("notifications.preferences.update.saved_announcement"), visible: :all)
      expect(
        user.preferences.reload.notification_preferences.dig("quiet_hours", "active_days")
      ).to contain_exactly("monday", "tuesday")
    end
  end

  describe "toggle visual feedback" do
    # The bug this guards: prior to using peer-checked: variants, the pill's
    # knob position was computed in Ruby at render time. Clicks updated the
    # invisible checkbox but the track/knob classes never refreshed, so the
    # pill appeared frozen even though the data was saved correctly. We
    # measure the knob's bounding-rect to be CSS-implementation-agnostic.
    it "moves the pill's knob horizontally when the toggle is clicked" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      toggle_id = find(:field, name: "notification_preferences[quiet_hours][enabled]", visible: :all)[:id]
      toggle_label = find(:label, for: toggle_id, match: :first, visible: :all)

      knob_left_js = <<~JS
        document.getElementById('#{toggle_id}')
                .closest('label')
                .querySelector('span > span:last-of-type')
                .getBoundingClientRect().left
      JS

      initial_x = page.evaluate_script(knob_left_js)

      toggle_label.click

      # Poll on the suite-owned wait budget, not a private 2s — a CSS
      # transition's rect change is not Capybara-retryable, and a sibling
      # example has blown a five-second budget on this contended runner
      # (#841/#857). The rescue keeps a timeout reporting through the
      # expectation's message instead of a bare Timeout::Error.
      moved = false
      begin
        Timeout.timeout(Capybara.default_max_wait_time) do
          sleep 0.05 until (moved = page.evaluate_script(knob_left_js) != initial_x)
        end
      rescue Timeout::Error
        moved = false
      end

      expect(moved).to eq(true), "Toggle pill knob did not move after click — visual feedback is broken"
    end
  end

  describe "timezone change drawer closes on save" do
    # Prior to fix: TimezonesController returned 204 No Content for every
    # path including the explicit-user-save flow, so Turbo got an empty
    # response and the <details> drawer stayed open, the summary still
    # showed the OLD timezone, and there was no save confirmation. Now
    # the override path returns a Turbo Stream that re-renders the
    # timezone surface (no `open` attribute, new value in summary) and
    # updates the page-level aria-live region.
    it "closes the drawer + updates the visible timezone summary on save" do
      user = sign_in_with_preferences
      user.preferences.update!(timezone: "America/Chicago")
      visit edit_settings_notification_preferences_path

      # Open the drawer by clicking the summary.
      find("summary", text: I18n.t("notifications.preferences.timezone.heading", default: "Your timezone")).click
      expect(page).to have_css("details[open]", count: 1)

      # Pick a different timezone and save. Option labels are the raw IANA
      # identifier (the picker helper uses no friendly-label mapping).
      within "details[open]" do
        select "America/Los_Angeles", from: I18n.t("notifications.preferences.timezone.picker_label")
        click_button I18n.t("notifications.preferences.timezone.save")
      end

      # Drawer closes (no details element has the `open` attribute).
      expect(page).to have_no_css("details[open]")
      # Summary reflects the new value without a page reload.
      expect(page).to have_text("America/Los_Angeles")
      # Server-side persistence.
      expect(user.preferences.reload.timezone).to eq("America/Los_Angeles")
    end
  end

  describe "quiet hours: deceptive enabled-with-zero-days warning" do
    # The value object treats active_days: [] as "quiet hours never active"
    # (see app/lib/notification_preferences.rb:99-102). When the user has
    # the QH toggle enabled BUT no day chips checked, the runtime is
    # silently off — the toggle is misleading. A warning surfaces the
    # contradiction so the user can either re-check a day or disable QH.
    def set_quiet_hours(user, enabled:, active_days:)
      user.preferences!.update!(
        notification_preferences: user.preferences.notification_preferences.merge(
          "quiet_hours" => { "enabled" => enabled, "active_days" => active_days }
        )
      )
    end

    it "shows the warning when quiet hours are enabled with zero active days" do
      user = sign_in_with_preferences
      set_quiet_hours(user, enabled: true, active_days: [])
      visit edit_settings_notification_preferences_path

      expect(page).to have_text(I18n.t("notifications.preferences.quiet_hours.empty_days_warning"))
    end

    # Asserts the warning EXISTS and is hidden, rather than that its text is
    # absent. The bare negation could not distinguish "correctly hidden" from
    # "never rendered" or "page broken" — it passed with the controller
    # deleted and with the <p> deleted. Same idiom as footer_cookies_spec.
    it "hides the warning when quiet hours are enabled with at least one active day" do
      user = sign_in_with_preferences
      set_quiet_hours(user, enabled: true, active_days: %w[monday wednesday friday])
      visit edit_settings_notification_preferences_path

      expect(page).to have_css("#quiet-hours-empty-days-warning", visible: :hidden)
      expect(page).to have_no_css("#quiet-hours-empty-days-warning", visible: true)
    end

    it "hides the warning when quiet hours are disabled regardless of days" do
      user = sign_in_with_preferences
      set_quiet_hours(user, enabled: false, active_days: [])
      visit edit_settings_notification_preferences_path

      expect(page).to have_css("#quiet-hours-empty-days-warning", visible: :hidden)
      expect(page).to have_no_css("#quiet-hours-empty-days-warning", visible: true)
    end

    it "live: clicking the last checked day to uncheck it reveals the warning without reload" do
      user = sign_in_with_preferences
      set_quiet_hours(user, enabled: true, active_days: %w[monday])
      visit edit_settings_notification_preferences_path

      expect(page).not_to have_text(I18n.t("notifications.preferences.quiet_hours.empty_days_warning"))

      # Click the Monday chip label to uncheck the underlying sr-only checkbox.
      # The chip id comes from UI::ChipGroupComponent, so locate the checkbox by
      # the name/value the form actually posts and follow its label, rather than
      # hardcoding an id the component owns.
      monday = find(
        'input[type="checkbox"][name="notification_preferences[quiet_hours][active_days][]"][value="monday"]',
        visible: :all
      )
      find(:label, for: monday[:id]).click

      expect(page).to have_text(I18n.t("notifications.preferences.quiet_hours.empty_days_warning"))
    end
  end

  describe "screen-reader semantic relationships (panel-review accessibility cluster)" do
    # When a toggle is rendered as disabled-but-always-on (the security
    # category), the visual help text says "Always on" — but without
    # programmatic association, SR users hear "Security, dimmed, checked"
    # with no idea why it's locked. aria-describedby points at the help
    # span so it's announced together with the control.
    it "the disabled+always-on security toggle has aria-describedby linking to its help text" do
      sign_in_with_preferences
      visit edit_settings_notification_preferences_path

      security_checkbox = find(
        'input[type="checkbox"][name="notification_preferences[notification_types][security]"][aria-disabled="true"]',
        visible: :all
      )
      described_by_id = security_checkbox["aria-describedby"]
      expect(described_by_id).to be_present, "security toggle must describe its disabled state to SR users"
      help = find("##{described_by_id}", visible: :all)
      expect(help.text).to include(I18n.t("notifications.preferences.notification_types.always_on"))
    end

    # When the deceptive empty-active-days state is visible, the warning
    # explains what's wrong. SR users navigating the day-chip group have
    # no signal the warning is tied to *this* group — fix via the group's
    # aria-describedby pointing at the warning's id.
    it "the Quiet Hours day-chip group references the empty-days warning via aria-describedby" do
      user = sign_in_with_preferences
      user.preferences!.update!(
        notification_preferences: user.preferences.notification_preferences.merge(
          "quiet_hours" => { "enabled" => true, "active_days" => [] }
        )
      )
      visit edit_settings_notification_preferences_path

      group = find('[role="group"][aria-labelledby="quiet-hours-active-days-label"]', visible: :all)
      described_by_id = group["aria-describedby"]
      expect(described_by_id).to be_present, "day-chip group must point at the warning so SR users link the two"
      # visible: :all, matching the sibling lookups of this same element at
      # the top and bottom of this block. What this example asserts is a
      # WIRING relationship — the group points at the warning — for which
      # visibility is irrelevant. Without it the lookup waited on JS and
      # flaked on loaded shards (#837).
      warning = find("##{described_by_id}", visible: :all)
      expect(warning.text).to include(I18n.t("notifications.preferences.quiet_hours.empty_days_warning"))
    end

    # A role=status live region only announces reliably when it is already in
    # the accessibility tree before its content appears. Toggling display on
    # the live region itself (the prior shape — role=status sat on the hidden
    # <p>) is the known-unreliable pattern Léonie flagged: the element pops
    # into existence and SRs may not fire. The warning must instead live inside
    # a STABLE wrapper that stays in the tree even while the warning is hidden.
    it "announces the empty-days warning via a stable live region, not by toggling the live region itself" do
      user = sign_in_with_preferences

      # Quiet hours disabled = warning hidden = the common case. The live
      # region must still be present and unhidden so a later reveal announces.
      user.preferences!.update!(
        notification_preferences: user.preferences.notification_preferences.merge(
          "quiet_hours" => { "enabled" => false, "active_days" => [] }
        )
      )
      visit edit_settings_notification_preferences_path

      warning = find("#quiet-hours-empty-days-warning", visible: :all)
      expect(warning[:role]).to be_blank,
        "the toggled warning <p> must not itself be the live region — a display:none region announces unreliably"

      live_region = warning.find(:xpath, "ancestor::*[@role='status'][1]")
      expect(live_region["aria-live"]).to eq("polite"),
        "the warning must sit inside a role=status aria-live=polite wrapper"
      expect(live_region[:class].to_s).not_to include("hidden"),
        "the live region wrapper must stay in the a11y tree (never hidden) so revealing the warning is announced"
    end
  end

  # #940: the retention select auto-saves. Arrowing through options fires
  # `change` per step in some browser and reader pairs, so a keyboard user
  # would write every intermediate value. The form debounces its submit, so
  # a run of changes settles into one save of the final value.
  describe "retention select settles before saving (#940)" do
    def preference_patches
      cdp_browser.network.traffic.count do |exchange|
        request = exchange.request
        # form_with method: :patch submits as POST with a _method override.
        request && %w[POST PATCH].include?(request.method) && request.url.include?(settings_notification_preferences_path)
      end
    end

    it "saves once, with the final value, after a quick run of changes" do
      user = sign_in_with_preferences
      visit edit_settings_notification_preferences_path
      options = NotificationPreferences::ALLOWED_RETENTION_DAYS
      labels = options.map { |days| I18n.t("notifications.preferences.advanced.retention_options.#{days}") }
      before = preference_patches

      labels.first(3).each { |label| select label, from: "retention-days" }

      expect(page).to have_css("#notifications-live", text: I18n.t("notifications.preferences.update.saved_announcement"), visible: :all)
      expect(user.preferences.reload.notification_preferences["retention_days"]).to eq(options[2])
      expect(preference_patches - before).to eq(1)
    end
  end
end
