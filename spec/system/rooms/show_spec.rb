require "rails_helper"

# MiClassrooms Phase 4 Task 5 (Brief §5.3): full system-spec coverage for the
# room detail page — header, characteristic chips, contact fallback, notes,
# the media suite (gallery lightbox, panorama, seating chart, floor
# plan), the share confirmation, and the axe-AAA both-themes sweep (the
# definitive a11y gate for the whole page, media included). Mirrors
# spec/system/find_a_room_spec.rb's tenancy setup: shared-posture stub +
# workspace-scoped building/room fixtures + sign_in_via_form.
RSpec.describe "Room show", type: :system do
  # Normalization-stable short_code (RoomCharacteristic#short_code is NOT
  # model-normalized, unlike CharacteristicDisplayRule#short_code, which
  # CodeNormalizer strips non-alphanumerics from) — "projector" survives
  # normalization unchanged, so the presenter's icon-key join hits and the
  # chip renders a real icon instead of falling back to FALLBACK_ICON.
  # Auto-joins `workspace` (the :shared posture stubbed above is already
  # active by the time this runs) under TenancyConfig.shared_join_role — a
  # non-admin role, matching the room's viewer-facing render (no inactive
  # banner, no admin-only affordances).
  # Regression coverage for two bugs caught in review then left unprotected
  # (the covering spec was written, then deleted before commit):
  #   1. notes/_list.html.erb's `:rich_text_body` eager-load — without it,
  #      rendering more than one note fires a query per note on the
  #      has_rich_text association, which trips Bullet.raise (enabled below
  #      via the app's `Bullet.raise = true` test config) as an N+1.
  #   2. notes/_note.html.erb's `<%= note.body %>` — using `note.body` (no
  #      `<%=`) swallows the RichText output; asserting the rendered body
  #      text below fails if that regresses.
  # One alert + one plain root note on the room, one note on the building —
  # three notes total, enough to trip the N+1 if the preload regresses.
  # Task 5: the full media suite, attached so every branch of
  # rooms/_media.html.erb renders real markup for the axe sweep below (not
  # just the "nothing attached" fallback). `room.jpg`/`seating_chart.pdf` are
  # dedicated fixtures (marcel-identified as image/jpeg and application/pdf
  # respectively); the gallery reuses the shared avatar.png fixture via the
  # :media_asset factory.
  # Scopes the axe sweep to the full WCAG 2.2 conformance set (A + AA + AAA,
  # the project's compliance target). wcag2aaa alone only runs axe's 3
  # AAA-only rules (color-contrast-enhanced, identical-links-same-purpose,
  # meta-refresh-no-exceptions) — baseline rules (label, button-name,
  # image-alt, aria-prohibited-attr, etc.) are tagged wcag2a/wcag2aa and were
  # never exercised under that filter. See find_a_room_spec.rb.
  #
  # Widening this surfaced a real aria-prohibited-attr failure (wcag2a,
  # SC 4.1.2): shared/_toasts.html.erb's always-present `#toast-pills` /
  # `#toast-cards` containers had `aria-label` on a bare `<div>` (implicit
  # role "generic", which doesn't support naming). Fixed at the source by
  # adding `role="region"` to both containers — every page benefits, not
  # just this one.
  it "renders the header, chips, media, notes, and share accessibly in both themes" do
    # Headless Chrome exposes navigator.share, which would relabel the button to
    # "Share" and open the OS sheet; force the clipboard-fallback path here so
    # the "Copy link" button + copied confirmation stay deterministic. The native
    # share sheet is exercised in its own example below.
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
           facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
    room_characteristic = create(:room_characteristic, room: room, workspace: workspace,
           short_code: "projector", description: "Media: Projector")
    create(:characteristic_display_rule, workspace: workspace,
           short_code: "projector", icon_key: "computer_desktop")
    user = create(:user)
    room_alert_note = create(:note, :alert, notable: room, workspace: workspace, author: user,
           body: "Projector bulb needs replacement")
    room_plain_note = create(:note, notable: room, workspace: workspace, author: user,
           body: "Room was repainted last spring")
    building_note = create(:note, notable: building, workspace: workspace, author: user,
           body: "Building elevator under maintenance")
    room.panorama.attach(io: file_fixture("room.jpg").open,
                          filename: "MAS1200-360.jpg", content_type: "image/jpeg")
    room.seating_chart.attach(io: file_fixture("seating_chart.pdf").open,
                               filename: "MAS1200-seating.pdf", content_type: "application/pdf")
    create_list(:media_asset, 2, owner: room, workspace: workspace)
      sign_in_via_form(user)
    axe_options = AxeAccessibility::DEFAULT_AXE_OPTIONS.dup
    cdp_add_init_script("Object.defineProperty(navigator,'share',{value:undefined,configurable:true});")
    visit room_path(room)

    expect(page).to have_selector("h1", text: room.display_name)
    expect(page).to have_content(
      I18n.t("rooms.show.capacity", students: room.instructional_seat_count, ada: room.ada_seat_count)
    )
    expect(page).to have_content("Projector")

    # room.room_contact is nil — every contact field falls back to
    # "Not available" rather than raising on a missing association.
    # room.room_contact is nil — the contact cards collapse to one honest
    # sentence instead of a wall of "Not available" rows (audit, Fried).
    expect(page).to have_content(I18n.t("rooms.show.contacts.none"))

    # Room notes (own alert + own plain) and the building's note all render
    # their RichText body content — protects the swallowed-body fix. Bullet
    # is active in test (raises on N+1), so rendering all three notes here
    # also protects the :rich_text_body eager-load fix implicitly: this
    # example would raise Bullet::Notification::UnoptimizedQueryError instead
    # of reaching these assertions if the preload regressed.
    expect(page).to have_content(room_alert_note.body.to_plain_text)
    expect(page).to have_content(room_plain_note.body.to_plain_text)
    expect(page).to have_content(building_note.body.to_plain_text)

    # Photo lightbox: UI::Dialog's own `modal` controller owns the focus
    # trap/Escape/restore — no bespoke JS needed. Opening the dialog shows
    # the full-size image; Escape closes it and returns focus to the thumb
    # that opened it (modal_controller#open records document.activeElement,
    # #close refocuses it).
    # Scoped to the native `dialog` tag (not the bare `[role='dialog']`
    # attribute selector) — biscuit-rails' cookie-consent banner also carries
    # `role="dialog"` on a plain `<div>`, and it stays on the page throughout,
    # so an unscoped selector both false-matches it opened and never closes
    # it after Escape.
    # Panorama pane is the media stage's default tab. Clicking "Load 360°"
    # must (1) hide the WHOLE overlay — a lingering inset-0 overlay swallows
    # every drag/zoom, the 2026-07-13 interaction bug — and (2) hand focus to
    # the viewer (hiding the focused button drops focus to <body>, WCAG
    # 2.4.3). Only non-WebGL DOM outcomes are asserted: pannellum builds
    # .pnlm-container and takes focus even when headless Chromium lacks WebGL
    # (it renders its error message inside), so this is CI-safe.
    expect(page).to have_button(I18n.t("rooms.show.load_panorama"))
    # Audit the PRE-load stage state before clicking: the Load button + hint
    # bubble over the poster photo only exist now — the end-of-example sweep
    # runs after the overlay is hidden and would never see them (this is the
    # state the mc-transparent-over-media / 44px checks exist to guard).
    #
    # IN BOTH THEMES, and that is the whole point of auditing here rather than
    # only at the end. Everything contrast-sensitive on this stage lives in the
    # PRE-load state — the Load button on bg-surface-overlay, the tooltip
    # bubble, the focus ring — and bg-surface-overlay resolves to a different
    # colour per theme, so a single-theme audit checks one of the two colours
    # that can actually fail. The end-of-example both-themes sweep runs after
    # the overlay is hidden, when there is almost nothing left on the stage to
    # evaluate; the coverage was exactly inverted.
    [ :light, :dark ].each do |theme|
      theme == :light ? ensure_light_mode : ensure_dark_mode
      expect(axe_violations(axe_options, include: "#room_panorama_stage")).to be_empty,
        "Accessibility violations on the pre-load panorama stage in #{theme} mode"
    end
    # Back to light for the rest of the example: everything below assumes the
    # default theme, and the closing sweep sets its own.
    ensure_light_mode

    click_button I18n.t("rooms.show.load_panorama")
    expect(page).to have_css("#room_panorama_stage .pnlm-container")
    expect(page).to have_no_css("[data-panorama-target='overlay']", visible: :visible)
    expect(page.evaluate_script("document.activeElement.classList.contains('pnlm-container')")).to be(true)

    # The CLAMP guard, and only that. Pannellum clamps hfov into [minHfov 50,
    # maxHfov 120] rather than rejecting it, so setting HFOV_DEG to 130 would
    # have Panorama::Rectilinear render a 130-degree view while the viewer
    # showed 120 — the image jumps on click and nothing anywhere errors. This
    # reads the LIVE camera back and fails when the constant leaves the range
    # the viewer will actually honour. It deliberately does NOT try to prove
    # the ERB -> Stimulus -> Pannellum wiring is live (HFOV_DEG, Pannellum's
    # own default, and the controller's fallback are all 100, so this number
    # cannot distinguish those); that is the injected-value example below.
    booted_hfov = page.evaluate_script(<<~JS)
      window.Stimulus.getControllerForElementAndIdentifier(
        document.querySelector('#room_panorama_stage'), 'panorama').viewer.getHfov()
    JS
    expect(booted_hfov).to be_within(0.01).of(Panorama::Rectilinear::HFOV_DEG)

    # Two-mode media stage (2026-08-07): the chip is the ONLY mode control —
    # clicking it switches from pano to photo mode, hiding (never removing)
    # the panorama pane, per the WebGL-survival rule. The photo pane is now
    # UI::Gallery end to end (no separate "main photo" hero), so the lightbox
    # proof goes through a frame slide, not a grid cell.
    click_button I18n.t("rooms.show.view_photos", count: 2)
    # `data-test='gallery'` is a LOOKBOOK-PREVIEW hook, not something
    # UI::GalleryComponent emits — on a real page the trigger is identified by
    # the Stimulus controllers it mounts (here, the frame's first visible
    # slide, which carries `gallery#open`).
    gallery_trigger = find("[data-controller~='gallery'] button", match: :first)
    gallery_trigger.click
    expect(page).to have_css("dialog[open] img")
    cdp_press("Escape")
    expect(page).to have_no_css("dialog[open]")
    restored_label = page.evaluate_script("document.activeElement.getAttribute('aria-label')")
    expect(restored_label).to eq(gallery_trigger["aria-label"])

    # Floor-plan link renders (the room has a floor) but is NOT clicked —
    # RoomsController#floor_plan ships in Task 6, so the route 500s until then.
    expect(page).to have_link(I18n.t("rooms.show.floor_plan_link", floor: room.floor.label))

    click_button I18n.t("rooms.show.share.button")
    expect(page).to have_content(I18n.t("rooms.show.share.copied"))

    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end

  # ONE assertion in place of the three that used to sit in the example above
  # (booted number, captured options object, and a `dataset.panoramaHfovSource`
  # attribute that existed in PRODUCTION code purely so a spec could read it
  # back — asserting a Stimulus framework internal rather than user-visible
  # behaviour). All three existed because 100 is simultaneously
  # Panorama::Rectilinear::HFOV_DEG, Pannellum's own hardcoded default
  # (vendor/javascript/pannellum.js, Va={hfov:100,...}), and the controller's
  # fallback — so the real number proves nothing about the wiring.
  #
  # Injecting a value the wiring cannot produce by accident removes that
  # ambiguity in one step: 70 is not HFOV_DEG, not Pannellum's default, and not
  # a clamp bound (minHfov 50 / maxHfov 120), so it can only reach getHfov() by
  # travelling data-panorama-hfov-value -> Stimulus value -> viewer options.
  # Severing any link in that chain lands on 100 and fails this.
  it "boots the viewer with the camera the DOM attribute asks for" do
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
           facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
    room_characteristic = create(:room_characteristic, room: room, workspace: workspace,
           short_code: "projector", description: "Media: Projector")
    create(:characteristic_display_rule, workspace: workspace,
           short_code: "projector", icon_key: "computer_desktop")
    user = create(:user)
    room_alert_note = create(:note, :alert, notable: room, workspace: workspace, author: user,
           body: "Projector bulb needs replacement")
    room_plain_note = create(:note, notable: room, workspace: workspace, author: user,
           body: "Room was repainted last spring")
    building_note = create(:note, notable: building, workspace: workspace, author: user,
           body: "Building elevator under maintenance")
    room.panorama.attach(io: file_fixture("room.jpg").open,
                          filename: "MAS1200-360.jpg", content_type: "image/jpeg")
    room.seating_chart.attach(io: file_fixture("seating_chart.pdf").open,
                               filename: "MAS1200-seating.pdf", content_type: "application/pdf")
    create_list(:media_asset, 2, owner: room, workspace: workspace)
      sign_in_via_form(user)
    visit room_path(room)
    expect(page).to have_button(I18n.t("rooms.show.load_panorama"))

    page.execute_script(
      "document.querySelector('#room_panorama_stage').dataset.panoramaHfovValue = '70'"
    )
    click_button I18n.t("rooms.show.load_panorama")
    expect(page).to have_css("#room_panorama_stage .pnlm-container")

    booted_hfov = page.evaluate_script(<<~JS)
      window.Stimulus.getControllerForElementAndIdentifier(
        document.querySelector('#room_panorama_stage'), 'panorama').viewer.getHfov()
    JS
    expect(booted_hfov).to be_within(0.01).of(70)
  end

  # role="application" suppresses browse mode, and the pre-load hint lives
  # inside the overlay the controller hides one line before focusing the
  # viewer. Without a surviving description, the keyboard user gives up arrow
  # keys and virtual navigation with no instructions present and no stated exit
  # (WCAG 3.3.2). Asserts the wiring AND that the text is actually reachable —
  # a dangling aria-describedby id names nothing.
  it "describes the booted viewer with keyboard instructions that survive the load" do
    workspace = create(:workspace, slug: "directory", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, name: "Mason Hall", workspace: workspace)
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
           facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
    room_characteristic = create(:room_characteristic, room: room, workspace: workspace,
           short_code: "projector", description: "Media: Projector")
    create(:characteristic_display_rule, workspace: workspace,
           short_code: "projector", icon_key: "computer_desktop")
    user = create(:user)
    room_alert_note = create(:note, :alert, notable: room, workspace: workspace, author: user,
           body: "Projector bulb needs replacement")
    room_plain_note = create(:note, notable: room, workspace: workspace, author: user,
           body: "Room was repainted last spring")
    building_note = create(:note, notable: building, workspace: workspace, author: user,
           body: "Building elevator under maintenance")
    room.panorama.attach(io: file_fixture("room.jpg").open,
                          filename: "MAS1200-360.jpg", content_type: "image/jpeg")
    room.seating_chart.attach(io: file_fixture("seating_chart.pdf").open,
                               filename: "MAS1200-seating.pdf", content_type: "application/pdf")
    create_list(:media_asset, 2, owner: room, workspace: workspace)
      sign_in_via_form(user)
    visit room_path(room)
    click_button I18n.t("rooms.show.load_panorama")
    expect(page).to have_css("#room_panorama_stage .pnlm-container")

    described_by = page.find("[data-panorama-target='viewer']")["aria-describedby"]
    expect(described_by).to be_present
    expect(page).to have_css("##{described_by}", text: I18n.t("rooms.show.panorama_instructions"),
                             visible: :all)
  end

  describe "hero identity placement (2026-07-15 panel, Option A)" do
    it "sits as a solid block BELOW the photo on mobile and overlays it from md up" do
      workspace = create(:workspace, slug: "directory", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, name: "Mason Hall", workspace: workspace)
      floor = create(:floor, building: building, workspace: workspace, label: "2")
      room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
             facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
      room_characteristic = create(:room_characteristic, room: room, workspace: workspace,
             short_code: "projector", description: "Media: Projector")
      create(:characteristic_display_rule, workspace: workspace,
             short_code: "projector", icon_key: "computer_desktop")
      user = create(:user)
      room_alert_note = create(:note, :alert, notable: room, workspace: workspace, author: user,
             body: "Projector bulb needs replacement")
      room_plain_note = create(:note, notable: room, workspace: workspace, author: user,
             body: "Room was repainted last spring")
      building_note = create(:note, notable: building, workspace: workspace, author: user,
             body: "Building elevator under maintenance")
      room.panorama.attach(io: file_fixture("room.jpg").open,
                            filename: "MAS1200-360.jpg", content_type: "image/jpeg")
      room.seating_chart.attach(io: file_fixture("seating_chart.pdf").open,
                                 filename: "MAS1200-seating.pdf", content_type: "application/pdf")
      create_list(:media_asset, 2, owner: room, workspace: workspace)
        sign_in_via_form(user)
      visit room_path(room)
      ensure_light_mode

      band_vs_pano = lambda do
        cdp_evaluate(<<~JS)
          (() => {
            const stage = document.querySelector("[data-testid='media-stage']");
            const pano = document.querySelector("#room_panorama_stage");
            const band = [...stage.children].find((c) => c.querySelector("h1"));
            const p = pano.getBoundingClientRect(), b = band.getBoundingClientRect();
            return { panoBottom: Math.round(p.bottom), bandTop: Math.round(b.top) };
          })()
        JS
      end

      cdp_resize(390, 1100)
      mobile = band_vs_pano.call
      expect(mobile["bandTop"]).to be >= (mobile["panoBottom"] - 2),
        "mobile: identity band should sit BELOW the panorama " \
        "(bandTop=#{mobile['bandTop']} panoBottom=#{mobile['panoBottom']})"

      cdp_resize(1280, 900)
      desktop = band_vs_pano.call
      expect(desktop["bandTop"]).to be < desktop["panoBottom"],
        "desktop: identity band should overlay the panorama bottom " \
        "(bandTop=#{desktop['bandTop']} panoBottom=#{desktop['panoBottom']})"
    end
  end

  describe "native share (2026-07-15 panel)" do
    it "opens the OS share sheet and relabels the trigger when navigator.share is available" do
      # Stub the share sheet before the page's JS runs so the controller sees it
      # on connect. Record the payload the app hands it.
      workspace = create(:workspace, slug: "directory", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, name: "Mason Hall", workspace: workspace)
      floor = create(:floor, building: building, workspace: workspace, label: "2")
      room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200",
             facility_code: "MAS1200", instructional_seat_count: 80, ada_seat_count: 2)
      room_characteristic = create(:room_characteristic, room: room, workspace: workspace,
             short_code: "projector", description: "Media: Projector")
      create(:characteristic_display_rule, workspace: workspace,
             short_code: "projector", icon_key: "computer_desktop")
      user = create(:user)
      room_alert_note = create(:note, :alert, notable: room, workspace: workspace, author: user,
             body: "Projector bulb needs replacement")
      room_plain_note = create(:note, notable: room, workspace: workspace, author: user,
             body: "Room was repainted last spring")
      building_note = create(:note, notable: building, workspace: workspace, author: user,
             body: "Building elevator under maintenance")
      room.panorama.attach(io: file_fixture("room.jpg").open,
                            filename: "MAS1200-360.jpg", content_type: "image/jpeg")
      room.seating_chart.attach(io: file_fixture("seating_chart.pdf").open,
                                 filename: "MAS1200-seating.pdf", content_type: "application/pdf")
      create_list(:media_asset, 2, owner: room, workspace: workspace)
        sign_in_via_form(user)
      cdp_add_init_script(<<~JS)
        window.__sharePayload = undefined;
        navigator.share = (data) => { window.__sharePayload = data; return Promise.resolve(); };
        navigator.canShare = () => true;
      JS
      visit room_path(room)

      trigger = find("[data-share-target='button']")
      expect(trigger).to have_text(I18n.t("rooms.show.share.native_button")) # relabelled "Share"

      trigger.click
      payload = nil
      15.times do
        payload = cdp_evaluate("window.__sharePayload || null")
        break if payload
        sleep 0.1
      end
      expect(payload).to be_present
      expect(payload["url"]).to include(room.rmrecnbr)               # the canonical room link
      expect(page).to have_no_content(I18n.t("rooms.show.share.copied")) # the sheet is the feedback
    end
  end
end
