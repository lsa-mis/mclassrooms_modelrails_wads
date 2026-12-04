module Sessions
  # The email-first step of signing in: send the right magic link and render one answer for every address.
  # See /docs/developer/security (Password sign-in).
  class LookupsController < ApplicationController
    allow_unauthenticated_access
    rate_limit to: 10, within: 3.minutes, only: :create,
      with: -> { redirect_to new_session_path, alert: t("sessions.create.rate_limited") }

    def create
      @email_lookup = EmailLookup.new(email_address: params[:email_address])

      unless @email_lookup.valid?
        render :email_error
        return
      end

      @email_address = @email_lookup.email_address
      user = User.find_by(email_address: @email_address)

      if user
        MagicLinkDelivery.deliver(user.email_address)
      elsif signups_open_for?(@email_address)
        MagicLinkDelivery.deliver(@email_address, registration: true)
      end
      render :check_email
    end
  end
end
