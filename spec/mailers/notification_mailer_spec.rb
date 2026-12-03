require "rails_helper"

RSpec.describe NotificationMailer, type: :mailer do
  # WCAG 2.2 AAA — screen-reader and preview-pane skim:
  # The H1 in an HTML email must describe the email's PURPOSE, not the
  # recipient's name. Greetings live in a <p> below the H1. The text/plain
  # part should mirror the same heading-first ordering for parity.

  def ada
    create(:user, email_address: "ada@example.com", first_name: "Ada")
  end

  def acme_admin_membership(user)
    create(:membership,
           user: user,
           workspace: create(:workspace, name: "Acme"),
           role: Role.find_or_create_by!(slug: "admin", workspace_id: nil) { |r| r.name = "Admin" })
  end

  # A real cache store, so EmailRecipientThrottle's increment counts.
  def self.use_memory_cache
    around do |ex|
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      ex.run
    ensure
      Rails.cache = original
    end
  end

  describe "#workspace_role_changed" do
    def role_changed_mail
      user = ada
      described_class.with(
        notification: nil,
        recipient: user,
        record: acme_admin_membership(user)
      ).workspace_role_changed
    end

    it "uses a localized purpose-driven H1, NOT the greeting" do
      mail = role_changed_mail

      html = mail.html_part.body.encoded
      heading = I18n.t("notification_mailer.workspace_role_changed.heading", workspace_name: "Acme")
      expect(html).to match(%r{<h1[^>]*>\s*#{Regexp.escape(heading)}\s*</h1>}m)
      # And the H1 must NOT be the greeting (recipient-name-first is wrong for skim).
      expect(html).not_to match(%r{<h1[^>]*>\s*Hi Ada,?\s*</h1>}m)
    end

    it "places the greeting in a <p> below the H1" do
      mail = role_changed_mail

      html = mail.html_part.body.encoded
      h1_index = html.index("<h1")
      greeting_index = html.index("Hi Ada")
      expect(h1_index).to be_present
      expect(greeting_index).to be_present
      expect(greeting_index).to be > h1_index
    end
  end

  describe "#workspace_invitation_expiring_soon" do
    def expiring_soon_mail
      user = create(:user, email_address: "grace@example.com", first_name: "Grace")
      invitation = create(:invitation,
                          invitable: create(:workspace, name: "Globex"),
                          email: user.email_address,
                          invited_by: create(:user),
                          expires_at: 24.hours.from_now)
      described_class.with(
        notification: nil,
        recipient: user,
        record: invitation
      ).workspace_invitation_expiring_soon
    end

    it "uses a localized purpose-driven H1, NOT the greeting" do
      mail = expiring_soon_mail

      html = mail.html_part.body.encoded
      heading = I18n.t("notification_mailer.workspace_invitation_expiring_soon.heading", workspace_name: "Globex")
      expect(html).to match(%r{<h1[^>]*>\s*#{Regexp.escape(heading)}\s*</h1>}m)
      expect(html).not_to match(%r{<h1[^>]*>\s*Hi Grace,?\s*</h1>}m)
    end

    it "places the greeting in a <p> below the H1" do
      mail = expiring_soon_mail

      html = mail.html_part.body.encoded
      h1_index = html.index("<h1")
      greeting_index = html.index("Hi Grace")
      expect(h1_index).to be_present
      expect(greeting_index).to be_present
      expect(greeting_index).to be > h1_index
    end
  end

  describe "#sign_in_from_new_device" do
    use_memory_cache

    # A real Noticed event, so params[:notification].params[:os] resolves.
    def new_device_mail
      user = ada
      described_class.with(
        notification: SignInFromNewDeviceNotifier.new(params: { user_agent: "Mozilla/5.0", os: "Macintosh" }),
        recipient: user,
        record: user
      ).sign_in_from_new_device
    end

    it "addresses the user's email address" do
      mail = new_device_mail

      expect(mail.to).to eq([ "ada@example.com" ])
    end

    it "subject substitutes the OS" do
      mail = new_device_mail

      expect(mail.subject).to eq(
        I18n.t("notification_mailer.sign_in_from_new_device.subject", os: "Macintosh")
      )
    end

    it "uses a localized purpose-driven H1, NOT the greeting" do
      mail = new_device_mail

      html = mail.html_part.body.encoded
      heading = I18n.t("notification_mailer.sign_in_from_new_device.heading")
      expect(html).to match(%r{<h1[^>]*>\s*#{Regexp.escape(heading)}\s*</h1>}m)
      expect(html).not_to match(%r{<h1[^>]*>\s*Hi Ada,?\s*</h1>}m)
    end

    it "places the greeting in a <p> below the H1" do
      mail = new_device_mail

      html = mail.html_part.body.encoded
      h1_index = html.index("<h1")
      greeting_index = html.index("Hi Ada")
      expect(h1_index).to be_present
      expect(greeting_index).to be_present
      expect(greeting_index).to be > h1_index
    end

    it "renders the OS in the body" do
      mail = new_device_mail

      expect(mail.html_part.body.encoded).to include("Macintosh")
      expect(mail.text_part.body.encoded).to include("Macintosh")
    end

    it "links to the connected accounts page" do
      mail = new_device_mail

      expect(mail.html_part.body.encoded).to include(settings_connected_accounts_url)
      expect(mail.text_part.body.encoded).to include(settings_connected_accounts_url)
    end
  end

  describe "#password_locked" do
    use_memory_cache

    def password_locked_mail(user)
      described_class.with(notification: nil, recipient: user, record: user).password_locked
    end

    it "tells the holder how long password sign-in is paused, under a purpose-driven H1" do
      user = ada

      mail = password_locked_mail(user)

      html = mail.html_part.body.encoded
      heading = I18n.t("notification_mailer.password_locked.heading")
      expect(mail.to).to eq([ "ada@example.com" ])
      expect(html).to match(%r{<h1[^>]*>\s*#{Regexp.escape(heading)}\s*</h1>}m)
      expect(mail.text_part.body.encoded).to include("Hi Ada", User::LOCK_DURATION.inspect)
    end

    it "links to sign-in, where an emailed link or a passkey still works" do
      user = ada

      mail = password_locked_mail(user)

      expect(mail.html_part.body.encoded).to include(new_session_url)
      expect(mail.text_part.body.encoded).to include(new_session_url)
    end

    it "stops at the per-recipient throttle" do
      user = ada

      sent = Array.new(EmailRecipientThrottle::CAP + 1) { password_locked_mail(user).to }

      expect(sent.last).to be_blank
    end
  end

  # A suspended user gets none of this mail, security mail included (#1132).
  describe "a suspended recipient" do
    def suspended_user
      create(:user, email_address: "held@example.com", suspended_at: Time.current)
    end

    it "builds no message for an ordinary notification" do
      suspended = suspended_user
      membership = acme_admin_membership(suspended)

      mail = described_class.with(notification: nil, recipient: suspended, record: membership)
                            .workspace_role_changed

      expect(mail.to).to be_blank, "a workspace notification reached a suspended recipient"
    end

    it "builds no message for security mail either" do
      suspended = suspended_user

      mail = described_class.with(notification: nil, recipient: suspended, record: suspended,
                                  ip_address: "203.0.113.1", user_agent: "probe")
                            .sign_in_from_new_device

      expect(mail.to).to be_blank, "security mail reached a suspended recipient"
    end

    it "still delivers to an active recipient" do
      active = ada
      membership = acme_admin_membership(active)

      mail = described_class.with(notification: nil, recipient: active, record: membership)
                            .workspace_role_changed

      expect(mail.to).to eq([ active.email_address ])
    end
  end
end
