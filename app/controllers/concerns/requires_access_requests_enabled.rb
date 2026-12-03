# Posture gate: with ACCESS_REQUESTS off, every access-request route 404s.
module RequiresAccessRequestsEnabled
  extend ActiveSupport::Concern

  included do
    before_action :ensure_access_requests_enabled
  end

  private

  def ensure_access_requests_enabled
    head :not_found unless Rails.configuration.x.signup.access_requests
  end
end
