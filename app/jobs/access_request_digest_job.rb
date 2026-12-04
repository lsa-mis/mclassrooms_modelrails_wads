# frozen_string_literal: true

# One count-and-link email per operator for requests nobody has been told about
# yet. update_all stamps digested_at without an audit row (nobody acted).
class AccessRequestDigestJob < ApplicationJob
  queue_as :mailers

  def perform
    return unless Rails.configuration.x.signup.access_requests

    ids = AccessRequest.undigested.ids
    return if ids.empty?

    operators = User.not_suspended.where(id: Operatorship.kept.select(:user_id))
    Rails.logger.warn("AccessRequestDigestJob: #{ids.size} new access requests but no operator to tell") unless operators.exists?
    operators.find_each do |operator|
      AccessRequestMailer.digest(operator, ids.size).deliver_later
    end
    AccessRequest.where(id: ids).update_all(digested_at: Time.current)
  end
end
