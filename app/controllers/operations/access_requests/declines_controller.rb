module Operations
  module AccessRequests
    class DeclinesController < BaseController
      include RequiresAccessRequestsEnabled

      def create
        access_request = AccessRequest.find(params[:access_request_id])
        authorize [ :operations, access_request ]

        if access_request.decline!(by: Current.user)
          redirect_to operations_access_requests_path, notice: t(".success")
        else
          redirect_to operations_access_requests_path, alert: t(".already_decided")
        end
      end
    end
  end
end
