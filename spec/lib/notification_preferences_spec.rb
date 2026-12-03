require "rails_helper"

RSpec.describe NotificationPreferences do
  # The post-migration JSONB shape; the old 5x3 matrix is dead (db/migrate/20260510212832_...).
  def default_jsonb
    {
      "notification_types" => {
        "security" => true,
        "account_access" => true,
        "workspace_activity" => true,
        "project_activity" => true,
        "billing" => true
      },
      "delivery_methods" => {
        "in_app" => { "enabled" => true },
        "email"  => { "enabled" => true, "frequency" => "instant" }
      },
      "quiet_hours" => {
        "enabled" => false,
        "start" => "22:00",
        "end" => "07:00",
        "allow_urgent" => true
      },
      "retention_days" => 90
    }
  end

  def daily_digest_jsonb
    default_jsonb.deep_merge("delivery_methods" => { "email" => { "frequency" => "daily" } })
  end

  def quiet_hours_jsonb(from:, to:, **extra)
    default_jsonb.deep_merge("quiet_hours" => { "enabled" => true, "start" => from, "end" => to }.merge(extra.transform_keys(&:to_s)))
  end

  def new_york = ActiveSupport::TimeZone["America/New_York"]

  # Wraps a user with a known timezone, as UserPreferences#time_zone resolves it (Time.zone fallback).
  def prefs_for(jsonb, timezone: "America/New_York")
    zone = (timezone && ActiveSupport::TimeZone[timezone]) || Time.zone
    user = double("User", preferences: double("UserPreferences", time_zone: zone))
    described_class.new(jsonb, user: user)
  end

  # deliver_now? means send through this channel now; defer_to_digest? means queue email for the digest.
  describe "#deliver_now?" do
    it "permits in_app for security under defaults" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.deliver_now?(category: "security", channel: "in_app")).to be true
    end

    it "permits email for workspace_activity under defaults" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.deliver_now?(category: "workspace_activity", channel: "email")).to be true
    end

    context "when notification_types disables a category" do
      it "denies the disabled category for in_app" do
        prefs = prefs_for(default_jsonb.deep_merge("notification_types" => { "workspace_activity" => false }))

        expect(prefs.deliver_now?(category: "workspace_activity", channel: "in_app")).to be false
      end

      it "denies the disabled category for email" do
        prefs = prefs_for(default_jsonb.deep_merge("notification_types" => { "workspace_activity" => false }))

        expect(prefs.deliver_now?(category: "workspace_activity", channel: "email")).to be false
      end

      it "still permits security regardless (security floor)" do
        prefs = prefs_for(default_jsonb.deep_merge("notification_types" => { "workspace_activity" => false }))

        expect(prefs.deliver_now?(category: "security", channel: "in_app")).to be true
      end
    end

    context "when delivery_methods disables a channel" do
      # A user who turns off email entirely accepts that security alerts won't email; in_app still gets them.
      it "denies that channel even for security (channel-disabled is honored except for in_app)" do
        prefs = prefs_for(default_jsonb.deep_merge("delivery_methods" => { "email" => { "enabled" => false } }))

        expect(prefs.deliver_now?(category: "security", channel: "email")).to be false
      end

      it "still permits security via in_app" do
        prefs = prefs_for(default_jsonb.deep_merge("delivery_methods" => { "email" => { "enabled" => false } }))

        expect(prefs.deliver_now?(category: "security", channel: "in_app")).to be true
      end
    end

    context "when email frequency is non-instant" do
      it "is false for email of non-security categories (queued for digest, not instant)" do
        prefs = prefs_for(daily_digest_jsonb)

        expect(prefs.deliver_now?(category: "workspace_activity", channel: "email")).to be false
      end

      it "still permits security email regardless of frequency" do
        prefs = prefs_for(daily_digest_jsonb)

        # Security is structurally always-instant — see spec decision #7.
        expect(prefs.deliver_now?(category: "security", channel: "email")).to be true
      end

      it "is unaffected for in_app channel (no digest concept)" do
        prefs = prefs_for(daily_digest_jsonb)

        expect(prefs.deliver_now?(category: "workspace_activity", channel: "in_app")).to be true
      end
    end

    context "with malformed JSONB (nil)" do
      it "returns false for any non-security request" do
        prefs = prefs_for(nil)

        expect(prefs.deliver_now?(category: "workspace_activity", channel: "in_app")).to be false
      end

      it "still permits security (security bypasses missing data)" do
        prefs = prefs_for(nil)

        expect(prefs.deliver_now?(category: "security", channel: "in_app")).to be true
      end
    end

    it "rejects unknown category" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.deliver_now?(category: "unicorns", channel: "in_app")).to be false
    end

    it "rejects unknown channel" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.deliver_now?(category: "security", channel: "carrier_pigeon")).to be false
    end

    # Callers needn't know the JSONB is string-keyed: coercion happens at the boundary.
    context "with Symbol category/channel arguments (boundary normalization)" do
      it "treats a symbol category and channel the same as their string forms for email" do
        prefs = prefs_for(default_jsonb)

        expect(prefs.deliver_now?(category: :workspace_activity, channel: :email)).to be true
      end

      it "treats a symbol category and channel the same as their string forms for in_app" do
        prefs = prefs_for(default_jsonb)

        expect(prefs.deliver_now?(category: :security, channel: :in_app)).to be true
      end

      it "still rejects unknown symbols" do
        prefs = prefs_for(default_jsonb)

        expect(prefs.deliver_now?(category: :unicorns, channel: :in_app)).to be false
      end
    end
  end

  describe "#defer_to_digest?" do
    it "is true for email of a non-security category under non-instant frequency" do
      prefs = prefs_for(daily_digest_jsonb)

      expect(prefs.defer_to_digest?(category: "workspace_activity", channel: "email")).to be true
    end

    it "is false when email frequency is instant (delivery happens now instead)" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.defer_to_digest?(category: "workspace_activity", channel: "email")).to be false
    end

    it "is false for security email even under non-instant frequency (always instant)" do
      prefs = prefs_for(daily_digest_jsonb)

      expect(prefs.defer_to_digest?(category: "security", channel: "email")).to be false
    end

    it "is false for the in_app channel (no digest concept)" do
      prefs = prefs_for(daily_digest_jsonb)

      expect(prefs.defer_to_digest?(category: "workspace_activity", channel: "in_app")).to be false
    end

    it "is false when the category is disabled (nothing to defer — it is dropped)" do
      prefs = prefs_for(daily_digest_jsonb.deep_merge("notification_types" => { "workspace_activity" => false }))

      expect(prefs.defer_to_digest?(category: "workspace_activity", channel: "email")).to be false
    end

    it "accepts Symbol arguments" do
      prefs = prefs_for(daily_digest_jsonb)

      expect(prefs.defer_to_digest?(category: :workspace_activity, channel: :email)).to be true
    end
  end

  describe "#quiet_hours_active?" do
    context "in-window same-day (start < end)" do
      it "returns true at 13:00 local" do
        prefs = prefs_for(quiet_hours_jsonb(from: "09:00", to: "17:00"))

        travel_to(new_york.parse("2026-05-10 13:00:00")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end
    end

    context "in-window overnight (after start, before midnight)" do
      it "returns true at 23:30 local" do
        prefs = prefs_for(quiet_hours_jsonb(from: "22:00", to: "07:00"))

        travel_to(new_york.parse("2026-05-10 23:30:00")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end
    end

    context "in-window overnight (after midnight, before end)" do
      it "returns true at 06:00 local" do
        prefs = prefs_for(quiet_hours_jsonb(from: "22:00", to: "07:00"))

        travel_to(new_york.parse("2026-05-10 06:00:00")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end
    end

    context "out-of-window same-day" do
      it "returns false at 20:00 local" do
        prefs = prefs_for(quiet_hours_jsonb(from: "09:00", to: "17:00"))

        travel_to(new_york.parse("2026-05-10 20:00:00")) do
          expect(prefs.quiet_hours_active?).to be false
        end
      end
    end

    context "out-of-window overnight" do
      it "returns false at 10:00 local" do
        prefs = prefs_for(quiet_hours_jsonb(from: "22:00", to: "07:00"))

        travel_to(new_york.parse("2026-05-10 10:00:00")) do
          expect(prefs.quiet_hours_active?).to be false
        end
      end
    end

    context "boundary: end is exclusive" do
      it "returns false at exactly 17:00 local (end is exclusive)" do
        prefs = prefs_for(quiet_hours_jsonb(from: "09:00", to: "17:00"))

        travel_to(new_york.parse("2026-05-10 17:00:00")) do
          expect(prefs.quiet_hours_active?).to be false
        end
      end
    end

    context "full-day window (00:00–23:59, the picker's max range)" do
      # Half-open [start, end) would leave a 1-minute hole at 23:59 (it made ~16 DND notifier specs flaky).
      it "is active even during the 23:59 minute (no all-day gap)" do
        prefs = prefs_for(quiet_hours_jsonb(from: "00:00", to: "23:59"))

        travel_to(new_york.parse("2026-05-10 23:59:30")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end
    end

    context "disabled" do
      it "returns false regardless of times" do
        jsonb = default_jsonb.deep_merge("quiet_hours" => { "enabled" => false, "start" => "00:00", "end" => "23:59" })

        expect(prefs_for(jsonb).quiet_hours_active?).to be false
      end
    end

    context "missing-timezone fallback" do
      it "falls back to Time.zone and does not raise" do
        prefs = prefs_for(quiet_hours_jsonb(from: "00:00", to: "23:59"), timezone: nil)

        expect { prefs.quiet_hours_active? }.not_to raise_error
      end
    end

    # active_days: lowercase day names, checked against the current day in the user's zone.
    # Missing means all seven days (legacy rows); an empty array means quiet hours never apply.
    context "active_days excludes today" do
      it "returns false when today's weekday is not in active_days" do
        # 2026-05-10 is a Sunday in America/New_York; active only Monday-Friday.
        prefs = prefs_for(quiet_hours_jsonb(from: "09:00", to: "17:00", active_days: %w[monday tuesday wednesday thursday friday]))

        travel_to(new_york.parse("2026-05-10 13:00:00")) do
          expect(prefs.quiet_hours_active?).to be false
        end
      end
    end

    context "active_days includes today" do
      it "returns true when today's weekday is in active_days and time is in window" do
        # 2026-05-11 is a Monday in America/New_York; active Monday only.
        prefs = prefs_for(quiet_hours_jsonb(from: "09:00", to: "17:00", active_days: %w[monday]))

        travel_to(new_york.parse("2026-05-11 13:00:00")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end
    end

    context "active_days empty array" do
      it "returns false (no days selected = quiet hours effectively off)" do
        prefs = prefs_for(quiet_hours_jsonb(from: "00:00", to: "23:59", active_days: []))

        travel_to(new_york.parse("2026-05-11 13:00:00")) do
          expect(prefs.quiet_hours_active?).to be false
        end
      end
    end

    context "active_days missing (legacy data backward compat)" do
      it "applies window every day when active_days key is absent" do
        # No active_days key: the legacy pre-PR row shape, which behaves as all 7 days active.
        prefs = prefs_for(quiet_hours_jsonb(from: "09:00", to: "17:00"))

        travel_to(new_york.parse("2026-05-11 13:00:00")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end
    end

    context "active_days with overnight window" do
      it "is active at 23:30 Sunday (day matches, time in window)" do
        prefs = prefs_for(quiet_hours_jsonb(from: "22:00", to: "07:00", active_days: %w[sunday]))

        travel_to(new_york.parse("2026-05-10 23:30:00")) do
          expect(prefs.quiet_hours_active?).to be true
        end
      end

      it "is NOT active at 06:00 Monday (time still in overnight wrap, but Monday not in active_days)" do
        # The day check uses the CURRENT day, not the day the window started; Sunday night through Monday needs Monday listed.
        prefs = prefs_for(quiet_hours_jsonb(from: "22:00", to: "07:00", active_days: %w[sunday]))

        travel_to(new_york.parse("2026-05-11 06:00:00")) do
          expect(prefs.quiet_hours_active?).to be false
        end
      end
    end
  end

  describe "#deliver_now? with quiet hours active" do
    def always_on_jsonb
      default_jsonb.deep_merge("quiet_hours" => { "enabled" => true, "start" => "00:00", "end" => "23:59" })
    end

    it "denies non-security categories when quiet hours are active" do
      prefs = prefs_for(always_on_jsonb)

      travel_to(new_york.parse("2026-05-10 12:00:00")) do
        expect(prefs.deliver_now?(category: "workspace_activity", channel: "email")).to be false
      end
    end

    it "still permits security category when quiet hours are active (security bypasses)" do
      prefs = prefs_for(always_on_jsonb)

      travel_to(new_york.parse("2026-05-10 12:00:00")) do
        expect(prefs.deliver_now?(category: "security", channel: "email")).to be true
      end
    end
  end

  describe "#email_frequency" do
    it "returns 'instant' under defaults" do
      expect(prefs_for(default_jsonb).email_frequency).to eq("instant")
    end

    it "returns 'daily' when configured" do
      expect(prefs_for(daily_digest_jsonb).email_frequency).to eq("daily")
    end

    it "returns 'instant' as fallback when key is absent" do
      expect(prefs_for({}).email_frequency).to eq("instant")
    end
  end

  describe "#digest_enabled?" do
    it "is false under defaults (email frequency = instant)" do
      expect(prefs_for(default_jsonb).digest_enabled?).to be false
    end

    it "is true when email frequency is daily" do
      expect(prefs_for(daily_digest_jsonb).digest_enabled?).to be true
    end

    it "is false when email channel is disabled (even if frequency was daily)" do
      jsonb = default_jsonb.deep_merge("delivery_methods" => { "email" => { "enabled" => false, "frequency" => "daily" } })

      expect(prefs_for(jsonb).digest_enabled?).to be false
    end
  end

  describe "#digest_cadence" do
    it "returns 'daily' when frequency is daily" do
      expect(prefs_for(daily_digest_jsonb).digest_cadence).to eq("daily")
    end

    it "returns 'weekly' when frequency is weekly" do
      jsonb = default_jsonb.deep_merge("delivery_methods" => { "email" => { "frequency" => "weekly" } })

      expect(prefs_for(jsonb).digest_cadence).to eq("weekly")
    end

    it "returns 'daily' as fallback when frequency is instant or absent" do
      expect(prefs_for(default_jsonb).digest_cadence).to eq("daily")
    end
  end

  describe "#retention_days" do
    it "returns the stored choice" do
      expect(described_class.new({ "retention_days" => 30 }).retention_days).to eq(30)
    end

    it "returns the default when the key is absent (a row written before the column default)" do
      expect(described_class.new({}).retention_days).to eq(described_class::DEFAULT_RETENTION_DAYS)
      expect(described_class::DEFAULT_RETENTION_DAYS).to eq(90)
    end

    it "returns the Never cap when the key is an explicit null (a pre-migration 'Never' choice)" do
      expect(described_class.new({ "retention_days" => nil }).retention_days).to eq(described_class::NEVER_CAP_DAYS)
      expect(described_class::NEVER_CAP_DAYS).to eq(365)
    end
  end

  describe "#merge with retention_days" do
    def retention_prefs = described_class.new(UserPreferences.new.notification_preferences)

    described_class::ALLOWED_RETENTION_DAYS.each do |days|
      it "accepts #{days} as a string and stores an integer" do
        prefs = retention_prefs

        expect(prefs.merge("retention_days" => days.to_s).retention_days).to eq(days)
      end
    end

    it "rejects 'never' now that the option is retired" do
      prefs = retention_prefs

      expect { prefs.merge("retention_days" => "never") }.to raise_error(described_class::InvalidChange)
    end

    it "rejects a blank value" do
      prefs = retention_prefs

      expect { prefs.merge("retention_days" => "") }.to raise_error(described_class::InvalidChange)
    end
  end

  describe "#next_due_at" do
    it "returns the next 8am in the user's own timezone for daily cadence" do
      prefs = prefs_for(daily_digest_jsonb)

      travel_to(new_york.parse("2026-04-30 14:00:00")) do
        expect(prefs.next_due_at).to eq new_york.parse("2026-05-01 08:00:00")
      end
    end

    it "returns 7 days out for weekly cadence" do
      prefs = prefs_for(default_jsonb.deep_merge("delivery_methods" => { "email" => { "frequency" => "weekly" } }))

      travel_to(new_york.parse("2026-04-30 14:00:00")) do
        expect(prefs.next_due_at).to eq new_york.parse("2026-05-07 08:00:00")
      end
    end

    it "falls back to Time.zone when the user has no usable timezone" do
      prefs = prefs_for(daily_digest_jsonb, timezone: nil)

      travel_to(Time.zone.parse("2026-04-30 14:00:00")) do
        expect(prefs.next_due_at).to eq Time.zone.parse("2026-05-01 08:00:00")
      end
    end
  end

  describe "constants" do
    it "lists 5 categories (unchanged)" do
      expect(described_class::CATEGORIES).to eq %w[security account_access workspace_activity project_activity billing]
    end

    it "lists 2 channels — digest folded into email" do
      expect(described_class::CHANNELS).to eq %w[in_app email]
    end

    it "lists 3 email frequencies" do
      expect(described_class::EMAIL_FREQUENCIES).to eq %w[instant daily weekly]
    end

    it "freezes all collection constants" do
      expect(described_class::CATEGORIES).to be_frozen
      expect(described_class::CHANNELS).to be_frozen
      expect(described_class::EMAIL_FREQUENCIES).to be_frozen
    end
  end

  # Validation, coercion and deep_merge live on the value object, not the controller (panel should-fix #7).
  describe "#merge (validation + coercion of partial changes)" do
    it "returns a new value object with the changes deep-merged in" do
      prefs = prefs_for(default_jsonb)

      merged = prefs.merge("quiet_hours" => { "enabled" => "true" })

      expect(merged).to be_a(described_class)
      expect(merged.to_h.dig("quiet_hours", "enabled")).to eq(true)
      # Sibling keys preserved (deep_merge, not overwrite).
      expect(merged.to_h.dig("quiet_hours", "start")).to eq("22:00")
    end

    it "leaves the receiver untouched (immutability — no half-applied state)" do
      prefs = prefs_for(default_jsonb)
      original = prefs.to_h

      prefs.merge("quiet_hours" => { "enabled" => "true" })

      expect(prefs.to_h).to eq(original)
    end

    it "returns self when changes are blank" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.merge({})).to equal(prefs)
    end

    it "coerces 'true'/'false' strings to booleans before merging" do
      prefs = prefs_for(default_jsonb)

      merged = prefs.merge("delivery_methods" => { "email" => { "enabled" => "false" } })

      expect(merged.to_h.dig("delivery_methods", "email", "enabled")).to eq(false)
    end

    it "raises InvalidChange for retention_days outside the allowed list" do
      prefs = prefs_for(default_jsonb)

      expect { prefs.merge("retention_days" => "999") }.to raise_error(NotificationPreferences::InvalidChange)
    end

    it "raises InvalidChange for an unknown notification_types category" do
      prefs = prefs_for(default_jsonb)

      expect { prefs.merge("notification_types" => { "moon_phase" => true }) }
        .to raise_error(NotificationPreferences::InvalidChange)
    end

    it "raises InvalidChange for an unknown email.frequency value" do
      prefs = prefs_for(default_jsonb)

      expect { prefs.merge("delivery_methods" => { "email" => { "frequency" => "fortnightly" } }) }
        .to raise_error(NotificationPreferences::InvalidChange)
    end

    it "raises InvalidChange for an invalid quiet_hours.start format" do
      prefs = prefs_for(default_jsonb)

      expect { prefs.merge("quiet_hours" => { "start" => "25:00" }) }
        .to raise_error(NotificationPreferences::InvalidChange)
    end

    it "strips Rails' empty-array sentinel from active_days" do
      prefs = prefs_for(default_jsonb)

      merged = prefs.merge("quiet_hours" => { "active_days" => [ "", "monday", "wednesday" ] })

      expect(merged.to_h.dig("quiet_hours", "active_days")).to eq([ "monday", "wednesday" ])
    end

    it "raises InvalidChange when active_days contains an unknown day" do
      prefs = prefs_for(default_jsonb)

      expect { prefs.merge("quiet_hours" => { "active_days" => [ "yesterday" ] }) }
        .to raise_error(NotificationPreferences::InvalidChange)
    end
  end

  describe "#digest_changed_by?" do
    it "is true when changes include delivery_methods.email.frequency" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.digest_changed_by?("delivery_methods" => { "email" => { "frequency" => "daily" } })).to eq(true)
    end

    it "is false when changes do not touch email frequency" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.digest_changed_by?("quiet_hours" => { "enabled" => "true" })).to eq(false)
    end

    it "is false for empty changes" do
      prefs = prefs_for(default_jsonb)

      expect(prefs.digest_changed_by?({})).to eq(false)
    end
  end

  # Enabled with zero days reads "Enabled" on the settings screen while quiet_hours_active? can never be true;
  # this predicate owns "deceptive" so the ERB and quiet_hours_warning_controller.js cannot disagree.
  describe "#quiet_hours_deceptive?" do
    it "is true when enabled with an explicitly empty day list" do
      prefs = described_class.new({ "quiet_hours" => { "enabled" => true, "active_days" => [] } })

      expect(prefs.quiet_hours_deceptive?).to be(true)
    end

    it "is false when enabled with at least one day" do
      prefs = described_class.new({ "quiet_hours" => { "enabled" => true, "active_days" => %w[monday] } })

      expect(prefs.quiet_hours_deceptive?).to be(false)
    end

    it "is false when disabled, whatever the days say" do
      prefs = described_class.new({ "quiet_hours" => { "enabled" => false, "active_days" => [] } })

      expect(prefs.quiet_hours_deceptive?).to be(false)
    end

    # Legacy rows predate active_days and behave as all seven days active, so only an emptied list is deceptive.
    it "is false when active_days is absent entirely" do
      prefs = described_class.new({ "quiet_hours" => { "enabled" => true } })

      expect(prefs.quiet_hours_deceptive?).to be(false)
    end
  end
end
