module MagicLinkDelivery
  # A throttled request skips create_for_email so an attacker cannot supersede
  # the user's pending link (SEC-9); see /docs/developer/security.
  def self.deliver(email, registration: false)
    return false unless EmailRecipientThrottle.allow!(email, kind: :magic_link)

    token = MagicLinkToken.create_for_email(email)
    return false unless token

    mail = registration ? MagicLinkMailer.registration_link(email, token) : MagicLinkMailer.sign_in_link(email, token)
    mail.deliver_later
    true
  end
end
