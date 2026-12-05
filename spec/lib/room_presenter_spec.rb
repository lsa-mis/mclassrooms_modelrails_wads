require "rails_helper"

RSpec.describe RoomPresenter do
  describe "#capacity_line" do
    it "interpolates the instructional and ADA seat counts" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      room.update!(ada_seat_count: 5)
      expect(described_class.new(room).capacity_line).to eq(I18n.t("rooms.show.capacity", students: 40, ada: 5))
    end

    it "coerces a nil ADA seat count to 0" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      expect(room.ada_seat_count).to be_nil
      expect(described_class.new(room).capacity_line).to eq(I18n.t("rooms.show.capacity", students: 40, ada: 0))
    end
  end

  describe "#media_summary" do
    it "lists the room's panorama and photo count" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      room.panorama.attach(io: File.open(Rails.root.join("spec/fixtures/files/room.jpg")), filename: "pano.jpg", content_type: "image/jpeg")

      expect(described_class.new(room).media_summary(photo_count: 2))
        .to eq([ I18n.t("rooms.edit.media_strip_panorama"), I18n.t("rooms.edit.media_strip_photos", count: 2) ].join(" · "))
    end

    it "says when the room has neither" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      expect(described_class.new(room).media_summary(photo_count: 0)).to eq(I18n.t("rooms.edit.media_strip_none"))
    end
  end

  describe "#stage_photos" do
    it "is the first five photos in gallery order, loaded once" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      photos = [ 3, 1, 6, 2, 5, 4 ].map { create(:media_asset, owner: room, workspace: room.workspace, position: it) }
      presenter = described_class.new(room)

      expect(presenter.stage_photos).to eq(photos.sort_by(&:position).first(5))
      expect(presenter.stage_photos).to be(presenter.stage_photos)
    end
  end

  describe "#chips" do
    it "sorts chips by short_code regardless of creation order" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "zzz")
      create(:room_characteristic, room: room, code: "c2", short_code: "mmm")
      create(:room_characteristic, room: room, code: "c3", short_code: "aaa")

      expect(described_class.new(room).chips.map(&:short_code)).to eq(%w[aaa mmm zzz])
    end

    it "builds a chip's label/description from the characteristic's own attributes" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "whiteboard",
                                    description: "Whiteboard", long_description: "Wall-mounted dry-erase board")

      chip = described_class.new(room).chips.first
      expect(chip.label).to eq("Whiteboard")
      # No override for "whiteboard": the label already IS the registrar term,
      # so nothing is appended — the tooltip stays the plain glossary line.
      expect(chip.description).to eq("Wall-mounted dry-erase board")
    end

    # 2026-07-16 panel (F): when a product override renames a chip, the
    # registrar's own term must stay discoverable in the supplementary tooltip.
    it "appends the registrar's original label to a humanized chip's tooltip" do
      # movetablet is renamed to "Tablet armchairs" by the override map; the
      # vendor's own "Moveable Tablet Chair" is preserved in parentheses.
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "movetablet",
                                    description: "Seating: Moveable Tablet Chair",
                                    long_description: "Movable chairs with a tablet writing surface.")

      chip = described_class.new(room).chips.first
      expect(chip.label).to eq(I18n.t("rooms.characteristic_label_overrides.movetablet"))
      expect(chip.description).to eq("Movable chairs with a tablet writing surface. (Moveable Tablet Chair)")
    end

    it "surfaces the registrar's original label alone when a humanized chip has no glossary description" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "movetablet",
                                    description: "Seating: Moveable Tablet Chair", long_description: nil)

      # Without a glossary sentence the tooltip is just the registrar term, so a
      # renamed chip never hides what the room actually lists.
      expect(described_class.new(room).chips.first.description).to eq("Moveable Tablet Chair")
    end

    it "falls back to FALLBACK_ICON when the characteristic has no matching display rule at all" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "norule")

      chip = described_class.new(room).chips.first
      expect(chip.icon_name).to eq(RoomPresenter::FALLBACK_ICON)
      expect(chip.team_learning).to be false
    end

    it "falls back to FALLBACK_ICON when the rule's icon_key is blank" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "blankicon", icon_key: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "blankicon")

      chip = described_class.new(room).chips.first
      expect(chip.icon_name).to eq(RoomPresenter::FALLBACK_ICON)
    end

    it "falls back to FALLBACK_ICON when the rule's icon_key isn't a registered icon" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "badicon", icon_key: "not_a_real_icon")
      create(:room_characteristic, room: room, code: "c1", short_code: "badicon")

      chip = described_class.new(room).chips.first
      expect(chip.icon_name).to eq(RoomPresenter::FALLBACK_ICON)
    end

    it "uses the rule's icon_key when it names a real registered icon" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "network", icon_key: "globe_alt")
      create(:room_characteristic, room: room, code: "c1", short_code: "network")

      chip = described_class.new(room).chips.first
      expect(chip.icon_name).to eq(:globe_alt)
    end
  end

  describe "FALLBACK_ICON" do
    # The plan's reference implementation names `:sparkles` as the fallback
    # icon; this checkout's icon catalog (app/assets/icons/{outline,solid})
    # does not ship a sparkles.svg, so `RoomPresenter` substitutes a
    # confirmed-registered icon instead (see the ADAPTATION comment above
    # `FALLBACK_ICON` in app/lib/room_presenter.rb). Asserting against the
    # constant itself — not a hardcoded `:sparkles` literal — means this
    # guard keeps working if the constant's value ever changes again.
    it "is a real, registered icon so a fallback chip can never raise IconRegistry::NotFound downstream" do
      expect(IconRegistry.exists?(RoomPresenter::FALLBACK_ICON)).to be true
    end
  end

  # Taxonomy phase 2 (2026-07-12 sprint): the room page buckets on the SAME
  # question-group vocabulary the Find-a-Room panel uses — category_override
  # holds the display-ready group name ("Seats & layout", …). One data lever,
  # one mental model across both pages.
  describe "feature grouping" do
    it "lands a rule-less characteristic in #other_features" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:room_characteristic, room: room, code: "c1", short_code: "mystery")

      expect(described_class.new(room).other_features.map(&:short_code)).to eq(%w[mystery])
    end

    it "lands an override OUTSIDE the question-group vocabulary in #other_features instead of dropping it" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "mystery", category_override: "Recording")
      create(:room_characteristic, room: room, code: "c1", short_code: "mystery")

      expect(described_class.new(room).other_features.map(&:short_code)).to eq(%w[mystery])
    end

    it "groups chips by CharacteristicDisplayRule#category_override, data-driven across all four question groups" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "whiteboard", category_override: "Write on")
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "projector", category_override: "Show & present")
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "capture", category_override: "Recorded & accessible")
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "tablet", category_override: "Seats & layout")
      %w[whiteboard projector capture tablet].each_with_index do |code, i|
        create(:room_characteristic, room: room, code: "c#{i}", short_code: code)
      end

      presenter = described_class.new(room)
      expect(presenter.write_on.map(&:short_code)).to eq(%w[whiteboard])
      expect(presenter.show_present.map(&:short_code)).to eq(%w[projector])
      expect(presenter.recorded_accessible.map(&:short_code)).to eq(%w[capture])
      expect(presenter.seats_layout.map(&:short_code)).to eq(%w[tablet])
    end

    it "picks team_learning rules into #team_based_learning across categories, without removing them from their own category" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "clicker",
                                            category_override: "Show & present", team_learning: true)
      create(:characteristic_display_rule, workspace: room.workspace, short_code: "podtable",
                                            category_override: "Seats & layout", team_learning: true)
      create(:room_characteristic, room: room, code: "c1", short_code: "clicker")
      create(:room_characteristic, room: room, code: "c2", short_code: "podtable")

      presenter = described_class.new(room)
      expect(presenter.team_based_learning.map(&:short_code)).to contain_exactly("clicker", "podtable")
      expect(presenter.show_present.map(&:short_code)).to include("clicker")
      expect(presenter.seats_layout.map(&:short_code)).to include("podtable")
    end
  end

  describe "#share_text" do
    it "joins display name, full address, capacity line, and URL with an em dash separator" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      presenter = described_class.new(room, url: "https://example.edu/rooms/1")

      expect(presenter.share_text.split(" — ")).to eq(
        [ room.display_name, building.full_address, presenter.capacity_line, "https://example.edu/rooms/1" ]
      )
    end

    it "omits a nil URL rather than leaving a trailing separator" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      presenter = described_class.new(room, url: nil)

      expect(presenter.share_text.split(" — ")).to eq(
        [ room.display_name, building.full_address, presenter.capacity_line ]
      )
    end
  end

  describe "#thumbnail" do
    it "prefers the flat panorama render over the bare panorama and the gallery" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, :with_flat_panorama, :with_panorama, building: building)
      create(:media_asset, owner: room, workspace: room.workspace)

      expect(described_class.new(room).thumbnail).to eq(room.flat_panorama)
    end

    it "falls back to the panorama's :poster variant when no flat render has landed" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, :with_panorama, building: building)
      create(:media_asset, owner: room, workspace: room.workspace)

      thumbnail = described_class.new(room).thumbnail
      poster = room.panorama.variant(:poster)

      expect(thumbnail.blob).to eq(poster.blob)
      expect(thumbnail.variation.digest).to eq(poster.variation.digest)
    end

    it "falls back to the subject-ranked first gallery image when no panorama is attached" do
      # Same tie construction as the gallery_ordered spec: subject rank must
      # beat position, so the LOWER-positioned rack shot still loses to front.
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      create(:media_asset, owner: room, workspace: room.workspace, position: 5, subject: "rack")
      front = create(:media_asset, owner: room, workspace: room.workspace, position: 9, subject: "front")

      expect(described_class.new(room).thumbnail.attachment).to eq(front.image.attachment)
    end

    it "is nil when the room has no media at all" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      expect(described_class.new(room).thumbnail).to be_nil
    end
  end

  describe "#thumbnail_variant" do
    it "resolves the requested named variant off the flat panorama render" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, :with_flat_panorama, building: building)

      card  = described_class.new(room).thumbnail_variant(:card)
      thumb = described_class.new(room).thumbnail_variant(:thumb)

      expect(card.blob).to eq(room.flat_panorama.blob)
      expect(card.variation.digest).to eq(room.flat_panorama.variant(:card).variation.digest)
      expect(thumb.variation.digest).to eq(room.flat_panorama.variant(:thumb).variation.digest)
    end

    it "serves the panorama's :poster variant regardless of the requested name when only the bare equirect exists" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, :with_panorama, building: building)

      variant = described_class.new(room).thumbnail_variant(:card)
      poster = room.panorama.variant(:poster)

      expect(variant.blob).to eq(poster.blob)
      expect(variant.variation.digest).to eq(poster.variation.digest)
    end

    it "resolves the requested variant off the subject-ranked first gallery image otherwise" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      front = create(:media_asset, owner: room, workspace: room.workspace, subject: "front")

      variant = described_class.new(room).thumbnail_variant(:card)

      expect(variant.blob).to eq(front.image.blob)
      expect(variant.variation.digest).to eq(front.image.variant(:card).variation.digest)
    end

    it "is nil when the room has no media at all" do
      building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
      room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                    instructional_seat_count: 40, ada_seat_count: nil)
      expect(described_class.new(room).thumbnail_variant(:card)).to be_nil
    end
  end

  describe "#as_json" do
    # rails_blob_url/rails_representation_url need a host — this isn't a
    # request spec, so Rails.application.routes.default_url_options has none
    # configured by default (only config.action_mailer.default_url_options
    # is set in config/environments/test.rb). Setting it here keeps URL
    # generation deterministic instead of raising ActionController::UrlGenerationError.
    around do |example|
      original = Rails.application.routes.default_url_options.dup
      Rails.application.routes.default_url_options[:host] = "test.host"
      example.run
      Rails.application.routes.default_url_options.replace(original)
    end

    context "a minimal room (no floor, unit, contact, or attachments)" do
      it "produces the room-show JSON shape with nil department/contacts and no media URLs" do
        building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
        room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                      instructional_seat_count: 40, ada_seat_count: nil)
        json = described_class.new(room, url: "https://example.edu/rooms/1").as_json

        expect(json).to include(
          id: room.id,
          rmrecnbr: room.rmrecnbr,
          facility_code: room.facility_code,
          display_name: room.display_name,
          nickname: room.nickname,
          floor_label: nil,
          room_number: room.room_number,
          room_type: room.room_type,
          square_feet: room.square_feet,
          instructional_seat_count: room.instructional_seat_count,
          ada_seat_count: room.ada_seat_count,
          department: nil,
          contacts: nil,
          characteristics: [],
          url: "https://example.edu/rooms/1"
        )
        expect(json[:building]).to eq(id: building.id, name: building.name, abbreviation: building.abbreviation)
        expect(json[:media]).to eq(
          thumbnail_url: nil, panorama_url: nil, seating_chart_url: nil, gallery_urls: []
        )
      end
    end

    context "a fully populated room" do
      it "populates floor_label, department, characteristics, contacts, and media URLs" do
        building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
        room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                      instructional_seat_count: 40, ada_seat_count: nil)
        floor = create(:floor, building: building, label: "2")
        unit = create(:unit, workspace: room.workspace, department_group: "ENGIN", description: "Engineering raw descr")
        create(:unit_display_name, workspace: room.workspace, department_group: "ENGIN", display_name: "College of Engineering")
        room.update!(floor: floor, unit: unit)
        create(:room_characteristic, room: room, code: "c1", short_code: "wifi")
        create(:room_contact, room: room)
        create(:media_asset, owner: room, position: 1)
        json = described_class.new(room).as_json

        expect(json[:floor_label]).to eq("2")
        expect(json[:department]).to eq(
          id: unit.id, description: "College of Engineering", group: "ENGIN", group_description: "Engineering raw descr"
        )
        expect(json[:characteristics]).to eq([ "wifi" ])

        expect(json[:contacts]).to eq(
          scheduling_name: "Scheduling Office",
          scheduling_email: "scheduling@example.edu",
          scheduling_phone: "734-555-0100",
          scheduling_detail_url: "https://example.edu/rooms/schedule",
          scheduling_usage_guidelines_url: "https://example.edu/rooms/guidelines",
          support_department_id: "1000",
          support_department_description: "Facilities Support",
          support_email: "support@example.edu",
          support_phone: "734-555-0199",
          support_url: "https://example.edu/support"
        )

        # thumbnail_url is a VARIANT of the first gallery asset, not the blob
        # itself — the two must not collapse to the same URL.
        expect(json[:media][:thumbnail_url]).to be_present
        expect(json[:media][:gallery_urls].size).to eq(1)
        expect(json[:media][:thumbnail_url]).not_to eq(json[:media][:gallery_urls].first)
        # Task 11: gallery_urls are :gallery (800px webp) representations, not
        # original blobs — a HEIC original would be undecodable in a browser.
        expect(json[:media][:gallery_urls]).to eq(
          [ url_helpers.rails_representation_url(room.gallery.first.image.variant(:gallery)) ]
        )
        expect(json[:media][:panorama_url]).to be_nil
        expect(json[:media][:seating_chart_url]).to be_nil
      end
    end

    # Task 11 scope addition: panorama_url and seating_chart_url served
    # original blobs too — same HEIC hazard as gallery_urls. The one survivor
    # is a PDF seating chart: `.variant` on a PDF raises, and the PDF itself
    # is the deliverable, so it keeps the original-blob URL.
    context "media attachments (representations, not blobs)" do
      it "serves the panorama as a :texture representation" do
        building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
        room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                      instructional_seat_count: 40, ada_seat_count: nil)
        room.panorama.attach(
          io: File.open(Rails.root.join("spec/fixtures/files/equirect.png")),
          filename: "pano.png",
          content_type: "image/png"
        )

        json = described_class.new(room).as_json

        expect(json[:media][:panorama_url]).to eq(
          url_helpers.rails_representation_url(room.panorama.variant(:texture))
        )
      end

      it "serves an image seating chart as a :lightbox representation" do
        building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
        room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                      instructional_seat_count: 40, ada_seat_count: nil)
        room.seating_chart.attach(
          io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")),
          filename: "seating.png",
          content_type: "image/png"
        )

        json = described_class.new(room).as_json

        expect(json[:media][:seating_chart_url]).to eq(
          url_helpers.rails_representation_url(room.seating_chart.variant(:lightbox))
        )
      end

      it "serves a flat-panorama room's thumbnail_url as a :thumb representation" do
        building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
        room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                      instructional_seat_count: 40, ada_seat_count: nil)
        room.flat_panorama.attach(
          io: File.open(Rails.root.join("spec/fixtures/files/equirect.png")),
          filename: "flat.png",
          content_type: "image/png"
        )

        json = described_class.new(room).as_json

        expect(json[:media][:thumbnail_url]).to eq(
          url_helpers.rails_representation_url(room.flat_panorama.variant(:thumb))
        )
      end

      it "keeps a PDF seating chart on its original blob URL" do
        building = create(:building, name: "Mason Hall", address: "419 S State St", city: "Ann Arbor", state: "MI", zip: "48109")
        room = create(:room, building: building, facility_code: "MLB1200", nickname: "Aud 3",
                      instructional_seat_count: 40, ada_seat_count: nil)
        room.seating_chart.attach(
          io: File.open(Rails.root.join("spec/fixtures/files/seating_chart.pdf")),
          filename: "seating.pdf",
          content_type: "application/pdf"
        )

        json = described_class.new(room).as_json

        expect(json[:media][:seating_chart_url]).to eq(
          url_helpers.rails_blob_url(room.seating_chart)
        )
      end
    end

    def url_helpers
      Rails.application.routes.url_helpers
    end
  end
end
