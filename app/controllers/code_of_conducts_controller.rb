class CodeOfConductsController < ApplicationController
  skip_onboarding_requirement
  skip_before_action :require_code_of_conduct
  prepend_before_action { head :not_found unless Rails.configuration.x.code_of_conduct.required }

  allow_unauthenticated_access only: :show

  # Until someone agrees, the app's navigation and banners lead nowhere, so the page stands alone.
  layout -> { agreement_owed? ? "onboarding" : "application" }
  helper_method :agreement_owed?

  def show
  end

  def update
    Current.user.accept_code_of_conduct! unless Current.user.accepted_code_of_conduct?
    redirect_to after_authentication_url, notice: t(".agreed")
  end

  private

  def agreement_owed?
    authenticated? && !Current.user.accepted_code_of_conduct?
  end
end
