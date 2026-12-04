# The public waitlist form of an invite-only instance; every address gets the same confirmation.
class AccessRequestsController < ApplicationController
  allow_unauthenticated_access
  include RequiresAccessRequestsEnabled
  rate_limit to: 5, within: 3.minutes, only: :create,
    with: -> { redirect_to new_access_request_path, alert: t("access_requests.create.rate_limited") }

  def new
    @access_request_form = AccessRequestForm.new
  end

  def create
    @access_request_form = AccessRequestForm.new(email_address: params[:email_address], note: params[:note].presence)

    if @access_request_form.valid?
      AccessRequest.request!(@access_request_form.email_address, note: @access_request_form.note)
      redirect_to new_access_request_path, notice: t(".confirmation")
    else
      render :new, status: :unprocessable_content
    end
  end
end
