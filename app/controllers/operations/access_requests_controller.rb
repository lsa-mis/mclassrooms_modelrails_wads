module Operations
  class AccessRequestsController < BaseController
    include RequiresAccessRequestsEnabled

    def index
      authorize [ :operations, AccessRequest ]
      @pagy, @access_requests = pagy(:offset, AccessRequest.pending_first)
    end
  end
end
