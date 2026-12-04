module Operations
  module AccessRequests
    class AdmissionsController < BaseController
      include RequiresAccessRequestsEnabled

      # admit! is false for a decided request, so a repeat submit sends no second link.
      def create
        access_request = AccessRequest.find(params[:access_request_id])
        authorize [ :operations, access_request ]

        if User.exists?(email_address: access_request.email_address)
          access_request.destroy!
          redirect_to operations_access_requests_path, alert: t(".already_has_account")
        elsif !access_request.admit!(by: Current.user)
          redirect_to operations_access_requests_path, alert: t(".already_decided")
        elsif MagicLinkDelivery.deliver(access_request.email_address, registration: true)
          redirect_to operations_access_requests_path, notice: t(".success")
        else
          redirect_to operations_access_requests_path, alert: t(".unsent")
        end
      end
    end
  end
end
